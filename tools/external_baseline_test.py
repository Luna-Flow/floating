import json
import random
import subprocess
import unittest
from dataclasses import asdict
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

import benchmark_host as host
import external_baseline as eb
import external_stats as stats


class NativeBuildTests(unittest.TestCase):
    # Moon 0.1.20261218 on Linux, with the output paths shortened.
    PLAN = (
        "/usr/bin/cc -c -O0 external.internal_test.c -o internal.o\n"
        "/usr/bin/cc -o limbs.o '-I$MOON_HOME/include' -g -c -fwrapv -fno-strict-aliasing "
        "'-ffp-contract=off' -Og ./library/src/internal/binary_kernel/luna_limbs.c\n"
        "/usr/bin/cc -o external.o '-I$MOON_HOME/include' -g -c -fwrapv -fno-strict-aliasing "
        "'-ffp-contract=off' -O2 '-DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_MIMALLOC' "
        "./_build/native/release/test/Luna-Flow/floating-tools/bench/external/external.blackbox_test.c\n"
    )

    def test_ordered_flags_are_from_blackbox_and_limbs_separately(self) -> None:
        args = eb.native_compile_args(self.PLAN)
        common = ["/usr/bin/cc", "-I$MOON_HOME/include", "-g", "-fwrapv", "-fno-strict-aliasing", "-ffp-contract=off"]
        self.assertEqual(args["external.blackbox_test.c"], [*common, "-O2", "-DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_MIMALLOC"])
        self.assertEqual(args["luna_limbs.c"], [*common, "-Og"])
        self.assertEqual(eb.moon_cc_flags({"compile_args": args}),
                         "-fwrapv -fno-strict-aliasing -ffp-contract=off -O2 -DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_MIMALLOC")
        stripped = eb.native_compile_args(self.PLAN.replace(" -g ", " ").replace("-Og", "-O2"))
        for name in eb.NATIVE_SOURCES:
            self.assertIn("-O2", stripped[name])
            self.assertNotIn("-g", stripped[name])

    def test_compiler_launchers_spaces_duplicates_and_missing_sources(self) -> None:
        row = "ccache '/opt/my gcc' -c -O1 '-DMSG=a b' -O3 'a b/luna_limbs.c' -o 'a b/limbs.o'\n"
        output = row + row + "clang -O2 external.blackbox_test.c -o linked\n"
        args = eb.native_compile_args(output)
        self.assertEqual(args["luna_limbs.c"], ["ccache", "/opt/my gcc", "-O1", "-DMSG=a b", "-O3"])
        self.assertIsNone(args["external.blackbox_test.c"])
        self.assertIsNone(eb.native_compile_args(row + self.PLAN)["luna_limbs.c"])

    def test_inspection_skips_cleanup_and_matches_both_floating_commands(self) -> None:
        extra = {"CC": "clang", "CODEX_MOON_TARGET_DIR": "obj dir"}
        with mock.patch.object(eb, "moon_environment", side_effect=dict), \
             mock.patch.object(eb.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, self.PLAN)) as run:
            env = eb.moon_build_environment(extra)
            build = eb.moon_native_build(env, True)
            self.assertTrue(build["strip"])
            self.assertEqual(build["switches"]["MOON_SEPARATE_COMPILATION"], "0")
            self.assertNotIn("PATH", build["switches"])
            plan = run.call_args.args[0]
            self.assertEqual(plan[:3], ["moon", "--target-dir", "obj dir"])
            self.assertEqual(plan[-1], "--dry-run")
            self.assertEqual(env["MOON_SEPARATE_COMPILATION"], "0")
            self.assertEqual(eb.moon_build_environment({"MOON_SEPARATE_COMPILATION": "1"})["MOON_SEPARATE_COMPILATION"], "1")
            for probe in (False, True):
                eb.run_floating(Path("inputs"), None, [], eb.PRESETS["quick"], 1, 0, extra, probe=probe, strip=True)
                actual = run.call_args.args[0]
                self.assertEqual(actual[:2], ["sh", "tools/run_moon_clean_exec.sh"])
                self.assertEqual(actual[2:], plan[3:-1])
                self.assertIn("--strip", actual)
                current = run.call_args.kwargs["env"]
                self.assertEqual(current["CC"], "clang")
                self.assertEqual(current["EXTBENCH_VERSION"], eb.module_version())
                self.assertEqual(current["EXTBENCH_MOON_FLAGS"], "moon test --release --strip --target native")
                self.assertEqual(current["CODEX_MOON_TARGET_DIR"], "obj dir")
            run.side_effect = subprocess.CalledProcessError(1, plan, output=self.PLAN)
            self.assertEqual(eb.moon_cc_flags(eb.moon_native_build(env)), "unknown")

    def test_strip_settings_and_diagnostic_outputs_are_isolated(self) -> None:
        parser = eb.build_parser()
        with TemporaryDirectory() as directory, mock.patch.object(eb, "DEFAULT_OUT", Path(directory) / "external"):
            outputs = set()
            for sub in ("run", "quick", "probe", "warmup"):
                for options in ([], ["--strip"]):
                    args = parser.parse_args([sub, "--target", "native", *options])
                    outputs.add(eb.measurement_directory(args, sub).name)
            self.assertEqual(len(outputs), 8)
            self.assertTrue({"external", "external-strip"}.issubset(outputs))
            with self.assertRaisesRegex(ValueError, "--strip"):
                eb.command_probe(parser.parse_args(["probe", "--target", "js", "--strip", "--skip-if-missing"]))
            for config in ("native", "wasm", "js"):
                with self.assertRaisesRegex(ValueError, "--strip"):
                    eb.command_run(parser.parse_args(["run", "--configuration", config, "--strip"]))
            root = Path(directory)
            (root / "round-0").mkdir()
            sample = root / "round-0/floating.log"
            sample.write_bytes(b"preserve")
            (root / "machine.json").write_text('{"moon_native_build":{"strip":false}}', encoding="utf-8")
            with self.assertRaisesRegex(RuntimeError, "--out"):
                eb.command_run(parser.parse_args(["run", "--strip", "--out", directory]))
            with self.assertRaisesRegex(RuntimeError, "--out"):
                eb.measurement_directory(parser.parse_args(["quick", "--out", directory]), "quick")
            self.assertEqual(sample.read_bytes(), b"preserve")

    def test_no_inherited_probe_reference_or_version(self) -> None:
        inherited = {"EXTBENCH_PROBE": "1", "EXTBENCH_REFERENCE": "old", "EXTBENCH_VERSION": "old",
                     "LUNA_FLOATING_PORTABLE": "1"}
        result = subprocess.CompletedProcess([], 0, self.PLAN)
        with mock.patch.object(eb, "moon_environment", side_effect=inherited.copy), \
             mock.patch.object(eb, "module_version", return_value="test-build"), \
             mock.patch.object(eb.subprocess, "run", return_value=result) as run:
            eb.run_floating(Path("inputs"), None, [], eb.PRESETS["quick"], 1, 0, strip=True)
            env = run.call_args.kwargs["env"]
            self.assertNotIn("EXTBENCH_PROBE", env)
            self.assertNotIn("EXTBENCH_REFERENCE", env)
            self.assertEqual(env["EXTBENCH_VERSION"], "test-build")
            self.assertEqual(env["CODEX_MOON_TARGET_DIR"], ".tmp/build-native-strip")
            self.assertEqual(eb.moon_native_build(env, True)["switches"]["LUNA_FLOATING_PORTABLE"], "1")
            with self.assertRaisesRegex(ValueError, "EXTBENCH_VERSION"):
                eb.parse_environment(["EXTBENCH_VERSION=old"])

    def test_build_modes_and_old_summaries(self) -> None:
        parser = eb.build_parser()
        self.assertNotIn("--strip", eb.moon_command())
        with mock.patch.object(eb, "measure_run", return_value=0) as measure, \
             mock.patch.object(Path, "mkdir"), mock.patch.object(Path, "glob", return_value=[]):
            eb.command_run(parser.parse_args(["run", "--strip"]))
            self.assertEqual(measure.call_args.args[4:6], ("native-strip", "native"))
        for sub in ("run", "quick", "probe", "warmup"):
            with self.assertRaisesRegex(ValueError, "--strip"):
                eb.measurement_target(parser.parse_args([sub, "--target", "js", "--strip"]))
        mt = {"target": "native", "moon_native_cc_flags": "-O2"}
        build = {"strip": False, "compile_args": eb.native_compile_args(self.PLAN)}
        new = dict(mt, moon_native_build=build)
        self.assertTrue(eb.native_build_warning(mt, new))
        self.assertFalse(eb.native_build_warning(new, new))
        self.assertFalse(eb.native_build_warning(new, {"target": "wasm"}))
        self.assertTrue(eb.native_build_warning(new, dict(new, moon_native_build=dict(build, strip=True))))


class ResumeTests(unittest.TestCase):
    CASE_LINE = "EXTBENCH_CASE=binary/add/53 round=0 passed=2 failed=0 validated=yes operands=8 distinct=8\n"

    def test_floating_round_only_appears_in_the_harness_case_line(self) -> None:
        plan = eb.RoundPlan(0, "floating", ("binary/add/53",))
        log = self.CASE_LINE + "EXTBENCH_FAILED=0\n"
        eb.check_timed_log(log, plan)
        for bad in (
            log.replace("round=0", "round=1"), log.replace(self.CASE_LINE, ""),
            self.CASE_LINE + log, log.replace("validated=yes", "validated=no"),
            log.replace("add", "mul"), log.replace("passed=2", "passed=1"),
            "EXTBENCH_FAILED=1\n" + log, self.CASE_LINE,
        ):
            with self.assertRaises(RuntimeError):
                eb.check_timed_log(bad, plan)

    @staticmethod
    def reference(case):
        return [dict(type="observation", phase="confirmatory", round=0, case=case, block=i, variant=v,
                     iterations=2, ops_per_iteration=8, elapsed_us=10.0 if v == "case" else 2.0)
                for i in range(eb.PRESETS["quick"].confirmatory) for v in ("case", "null")]

    @staticmethod
    def floating():
        out = []
        p = eb.PRESETS["quick"]
        for v in ("floating", "null"):
            common = dict(case="external/binary/add", scale="53bit", implementation=v)
            out.append(dict(common, type="validation", status="valid"))
            for i in range(p.confirmatory):
                out.append(dict(common, type="observation", phase="confirmatory", block_id=i + p.exploratory,
                                iterations=2, elapsed_us=4.0 if v == "floating" else 1.0, valid=True))
        return out

    def test_complete_side_needs_all_cases_and_both_members_of_every_block(self) -> None:
        p = eb.PRESETS["quick"]
        cases = ("binary/add/53", "binary/add/128")
        plan = eb.RoundPlan(0, "reference", cases)
        full = self.reference(cases[0]) + self.reference(cases[1])
        self.assertTrue(eb.complete_side(full, plan, "reference", p))
        for prefix in ([], self.reference(cases[0]), full[:-1]):
            self.assertFalse(eb.complete_side(prefix, plan, "reference", p))
        for conflict in (full + full[:1], [dict(full[0], round=1)], [dict(full[0], case="unknown")]):
            with self.assertRaises(RuntimeError):
                eb.complete_side(conflict, plan, "reference", p)
        single = eb.RoundPlan(0, "floating", cases[:1])
        rows = self.floating()
        self.assertTrue(eb.complete_side(rows, single, "floating", p))
        self.assertFalse(eb.complete_side(rows[:-1], single, "floating", p))
        self.assertFalse(eb.complete_side(rows[1:], single, "floating", p))
        with self.assertRaises(RuntimeError):
            eb.complete_side(rows + rows[-1:], single, "floating", p)

    def test_resuming_checks_the_run_before_overwriting_any_evidence(self) -> None:
        info = dict(cpu="cpu", arch="arch", os="os", kernel="os", cc="cc", moon="moon", moonc="moonc", libraries={"version": 1},
                    moon_native_cc_flags="-O2", git_revision="rev1", git_dirty=False)
        info["moon_native_build"] = {"strip": False, "compile_args": eb.native_compile_args(NativeBuildTests.PLAN)}
        info["moon_native_executable_sha256"] = "abc"
        oracle = b"oracle"

        def prepare(args, root, protocol, environment, target):
            inputs, reference = root / "inputs.txt", root / "reference.txt"
            inputs.write_text(str(args.input_seed), encoding="utf-8")
            reference.write_bytes(oracle)
            (root / "probe.log").write_text(target, encoding="utf-8")
            return eb.PreparedRun(root / "extbench", {}, inputs, reference, [], ["binary/add/53"], {}, {}, {}, {}, {})

        with (
            TemporaryDirectory() as directory,
            mock.patch.object(eb, "prepare_run", side_effect=prepare),
            mock.patch.object(eb, "machine_description", side_effect=lambda *_: dict(info)),
            mock.patch.object(eb, "runtime_versions", return_value={}),
            mock.patch.object(eb, "plan_rounds", return_value=[]) as plans,
            mock.patch.object(eb, "recorded_operand_counts", return_value={}),
            mock.patch.object(eb, "finish", return_value=0) as finish,
        ):
            root = Path(directory)
            parser = eb.build_parser()
            cmd = ["run", "--out", directory, "--rounds", "2", "--input-seed", "5", "--preset", "quick", "--no-gate"]
            self.assertEqual(eb.command_run(parser.parse_args(cmd)), 0)
            cmd.append("--resume")
            (root / "round-0").mkdir()
            (root / "round-0/reference.jsonl").write_bytes(b"original")

            def snapshot():
                return {p.relative_to(root): p.read_bytes() for p in root.rglob("*") if p.is_file()}

            def reject(reason, *extra):
                before = snapshot()
                with self.assertRaisesRegex(RuntimeError, reason):
                    eb.command_run(parser.parse_args(cmd + list(extra)))
                self.assertEqual(snapshot(), before)

            for reason, flag, value in (
                ("inputs_sha256", "--input-seed", "6"),
                ("order_seed", "--seed", "42"),
                ("target", "--target", "js"),
                ("floating_environment", "--moon-env", "K=V"),
                ("measurement_protocol", "--warmup-us", "1234"),
                ("measurement_protocol", "--rounds", "1"),
            ):
                with self.subTest(option=flag):
                    reject(reason, flag, value)
            info["moon_native_executable_sha256"] = "def"
            reject("moon_native_executable_sha256")
            info["moon_native_executable_sha256"] = "abc"
            settings = info.pop("moon_native_build")
            reject("moon_native_build")
            info["moon_native_build"] = dict(settings, compile_args=eb.native_compile_args(NativeBuildTests.PLAN.replace("-Og", "-O2")))
            reject("moon_native_build")
            info["moon_native_build"] = dict(settings, switches={"LUNA_FLOATING_PORTABLE": "1"})
            reject("moon_native_build")
            info["moon_native_build"] = settings
            oracle = b"changed"
            reject("reference_sha256")
            oracle = b"oracle"
            info["git_revision"] = "rev2"
            reject("git_revision")
            info["git_revision"] = "rev1"
            info["git_dirty"] = True
            with mock.patch.object(eb.subprocess, "check_output", return_value=b"new diff"):
                reject("tracked_diff_sha256")
            info["git_dirty"] = False
            (root / "reference.txt").write_bytes(b"stale")
            reject("reference.txt")
            (root / "reference.txt").write_bytes(oracle)
            self.assertEqual(finish.call_count, 1)
            self.assertEqual(eb.command_run(parser.parse_args(cmd + ["--rounds", "3"])), 0)
            self.assertEqual(finish.call_count, 2)
            meta = json.loads((root / "machine.json").read_text(encoding="utf-8"))
            self.assertEqual(meta["measurement_protocol"]["rounds"], 3)
            self.assertEqual((root / "round-0/reference.jsonl").read_bytes(), b"original")
            rows = self.floating()
            (root / "round-0/floating.jsonl").write_text("".join(json.dumps(e) + "\n" for e in rows), encoding="utf-8")
            log = "".join(eb.EVENT_MARKER + json.dumps(e) + "\n" for e in rows) + self.CASE_LINE + "EXTBENCH_FAILED=0\n"
            (root / "round-0/floating.log").write_text(log, encoding="utf-8")
            reference = root / "round-0/reference.jsonl"
            data = "".join(json.dumps(e) + "\n" for e in self.reference("binary/add/53"))
            reference.write_text(data, encoding="utf-8")
            meta["contention"] = [{"round": 0, "side": "reference", "other_cpu_pct_before": 12.5}]
            (root / "machine.json").write_text(json.dumps(meta), encoding="utf-8")
            plans.return_value = [eb.RoundPlan(0, "reference", ("binary/add/53",))]
            with mock.patch.object(eb, "sample_foreign_cpu", side_effect=AssertionError("resampled CPU on replay")):
                self.assertEqual(eb.command_run(parser.parse_args(cmd + ["--rounds", "3"])), 0)
            self.assertEqual(json.loads((root / "machine.json").read_text(encoding="utf-8"))["contention"], meta["contention"])
            (root / "round-0/floating.log").write_text(log.replace("round=0", "round=2"), encoding="utf-8")
            reject("wrong round", "--rounds", "3")
            (root / "round-0/floating.log").write_text(log, encoding="utf-8")
            reference.write_text(data + data, encoding="utf-8")
            reject("duplicate observation", "--rounds", "3")
            reference.write_text(data.splitlines()[0], encoding="utf-8")

            def rerun(binary, inputs, path, *args):
                self.assertNotEqual(path, reference)
                path.write_text(data, encoding="utf-8")

            with (
                mock.patch.object(eb, "run_reference", side_effect=rerun) as retake,
                mock.patch.object(eb, "run_floating", side_effect=AssertionError("repeated a complete side")),
                mock.patch.object(eb, "sample_foreign_cpu", return_value=0.0),
                mock.patch.object(eb, "thermal_state", return_value={}),
            ):
                self.assertEqual(eb.command_run(parser.parse_args(cmd + ["--rounds", "3"])), 0)
                retake.assert_called_once()
                collected = finish.call_args.args[0]
                self.assertEqual(len(collected.reference_pairs["binary/add/53"][0]), 4)
                self.assertEqual(len(collected.floating_pairs["binary/add/53"][0]), 4)
                self.assertEqual(reference.read_text(encoding="utf-8"), data)
            (root / "machine.json").unlink()
            reject("machine.json")


class MachineDescriptionTests(unittest.TestCase):
    def test_shared_libraries_skip_addresses_and_ignore_the_virtual_dso(self) -> None:
        listing = (
            "linux-vdso.so.1 (0x7fb7)\n"
            "libc.so.6 => /lib path/libc.so.6 (0xaf00)\n"
            "/lib64/ld-linux-x86-64.so.2 (0x7f00)\n"
        )
        with (
            mock.patch.object(eb.platform, "system", return_value="Linux"),
            mock.patch.object(eb, "capture", return_value=listing) as capture,
            mock.patch.object(eb, "sha256_file", side_effect=lambda path: "hash-" + path.name) as digest,
        ):
            names = ("libc.so.6", "ld-linux-x86-64.so.2")
            self.assertEqual(eb.reference_shared_libraries(Path("extbench")), {k: "hash-" + k for k in names})
            self.assertEqual(digest.call_args_list[0], mock.call(Path("/lib path/libc.so.6")))
            capture.return_value += "libmpfr.so.6 => not found\n"
            self.assertEqual(eb.reference_shared_libraries(Path("extbench")), {})
            capture.return_value = listing
            digest.side_effect = FileNotFoundError
            self.assertEqual(eb.reference_shared_libraries(Path("extbench")), {})

    def test_a_change_in_just_one_library_rejects_reduction_and_resume(self) -> None:
        import argparse
        import json

        first = {"libc.so.6": "before", "libm.so.6": "same"}
        last = {**first, "libc.so.6": "after"}
        meta = {"reference_shared_libraries": first}
        eb.check_shared_libraries({}, first)
        eb.check_shared_libraries(meta, {})
        eb.check_shared_libraries(meta, dict(reversed(list(first.items()))))
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "round-0").mkdir()
            (root / "machine.json").write_text(json.dumps(meta), encoding="utf-8")
            previous = root / "inputs.txt"
            previous.write_bytes(b"prior operands")
            args = argparse.Namespace(decnumber_src=None, prefix=root, cc="cc", cflags="", resume=True)
            with (
                mock.patch.object(eb, "build_harness", return_value=root / "extbench"),
                mock.patch.object(eb, "reference_shared_libraries", return_value=last),
                self.assertRaisesRegex(RuntimeError, "changed: libc.so.6[.]"),
            ):
                eb.prepare_run(args, root, eb.PRESETS["quick"], {}, "native")
            self.assertEqual(previous.read_bytes(), b"prior operands")
            mixed = {**meta, "reference_shared_libraries_end": last}
            with self.assertRaisesRegex(RuntimeError, "changed: libc.so.6[.]"):
                eb.finish(eb.Collected(), eb.PRESETS["quick"], 1, mixed, root)
            self.assertFalse((root / "results.json").exists())
            (root / "machine.json").write_text(json.dumps(mixed), encoding="utf-8")
            (root / "results.json").write_text("{}", encoding="utf-8")
            with mock.patch.object(eb, "SUMMARY_DIR", root / "copies"), self.assertRaisesRegex(RuntimeError, "changed"):
                eb.command_publish(argparse.Namespace(out=root))
            self.assertFalse((root / "copies").exists())

    def test_uses_observed_arch_and_memory_for_linux_history(self) -> None:
        build = {"strip": False, "compile_args": eb.native_compile_args(NativeBuildTests.PLAN)}
        with mock.patch.object(eb.platform, "system", return_value="Linux"), \
             mock.patch.object(eb.platform, "machine", return_value="aarch64"), \
             mock.patch.object(eb, "capture", return_value="test"), \
             mock.patch.object(eb, "moon_environment", return_value={}), \
             mock.patch.object(eb, "moon_native_build", return_value=build) as inspect, \
             mock.patch.object(host, "physical_memory_bytes", return_value="8589934592"), \
             mock.patch.object(host, "mains_status", return_value=""), \
             mock.patch.object(host, "load_average", return_value=()):
            meta = eb.machine_description({}, "cc")
            self.assertEqual(meta["moon_native_build"], build)
            self.assertNotIn("moon_native_build", eb.machine_description({}, "cc", "wasm"))
            self.assertNotIn("moon_native_cc_flags", eb.machine_description({}, "cc", "js"))
            inspect.assert_called_once()
        self.assertEqual(meta["arch"], "aarch64")
        self.assertEqual(meta["memory_bytes"], "8589934592")
        self.assertEqual(meta["power"], [])
        self.assertEqual(meta["load_average_start"], ())

    def test_unknown_memory_and_load_stay_empty(self) -> None:
        with mock.patch.object(host, "os") as probe:
            probe.name = "posix"
            probe.sysconf.side_effect = [4096, 2048, -1, -1, OSError()]
            self.assertEqual(host.physical_memory_bytes(), "8388608")
            self.assertEqual(host.physical_memory_bytes(), "")
            self.assertEqual(host.physical_memory_bytes(), "")
            probe.getloadavg.side_effect = [OSError(), AttributeError()]
            self.assertEqual(host.load_average(), ())
            self.assertEqual(host.load_average(), ())

    def test_only_observed_mains_sensors_supply_power_state(self) -> None:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertEqual(host.mains_status(root / "missing"), "")
            self.assertEqual(host.mains_status(root), "")
            for name, kind in (("BAT0", "Battery"), ("AC0", "Mains"), ("AC1", "Mains")):
                (root / name).mkdir()
                (root / name / "type").write_text(kind + "\n")
                if name == "BAT0":
                    self.assertEqual(host.mains_status(root), "")
                else:
                    (root / name / "online").write_text("0\n")
            self.assertEqual(host.mains_status(root), "Mains offline")
            (root / "AC1" / "online").write_text("1\n")
            self.assertEqual(host.mains_status(root), "Mains online")
            (root / "AC1" / "online").write_text("unknown\n")
            self.assertEqual(host.mains_status(root), "")


class ReplayedRoundTests(unittest.TestCase):
    def test_report_uses_the_observed_validation_protocol_and_operand_file(self) -> None:
        import argparse
        import json

        with TemporaryDirectory() as directory:
            root = Path(directory)
            inputs = root / "inputs.txt"
            inputs.write_text(
                "# external-baseline inputs v1 seed=4 operands-per-case=2\n"
                "binary add 53 0 1 2\nbinary add 53 1 1 2\n"
                "binary ln 53 0 1\nbinary ln 53 1 2\nbinary_check mul 53 0 1 2\n",
                encoding="utf-8",
            )
            settings = {**asdict(eb.PRESETS["quick"]), "warmup_time_us": 2718.0}
            meta = {"inputs_sha256": eb.sha256_file(inputs), "order_seed": 5, "preset": "quick", "measurement_protocol": settings}
            (root / "machine.json").write_text(json.dumps(meta), encoding="utf-8")
            for index in range(2):
                d = root / f"round-{index}"
                d.mkdir()
                (d / "reference.jsonl").write_text("", encoding="utf-8")
                (d / "floating.jsonl").write_text("{}\n", encoding="utf-8")
                (d / "floating.log").write_text(eb.EVENT_MARKER + "{}\nEXTBENCH_FAILED=0\n", encoding="utf-8")
            with mock.patch.object(eb, "finish", return_value=0) as finish:
                self.assertEqual(eb.command_report(argparse.Namespace(out=root)), 0)
                collected, protocol = finish.call_args.args[:2]
            self.assertEqual(eb.validation_document(collected)["status"], eb.VALIDATED)
            self.assertEqual(collected.distinct_operands, {"binary/add/53": 1, "binary/ln/53": 2})
            self.assertEqual(protocol.warmup_time_us, 2718.0)
            self.assertEqual(protocol.rounds, 2)
            (d / "floating.log").unlink()
            with mock.patch("builtins.print"):
                eb.read_floating_round(collected, 1, d)
            self.assertEqual(eb.validation_document(collected)["status"], eb.VALIDATION_UNKNOWN)
            (d / "floating.log").write_text("EXTBENCH_FAILED=0\n", encoding="utf-8")
            with self.assertRaisesRegex(RuntimeError, "events disagree"):
                eb.read_floating_round(collected, 1, d)
            inputs.write_text("changed", encoding="utf-8")
            with self.assertRaisesRegex(RuntimeError, "input checksum"):
                eb.command_report(argparse.Namespace(out=root))


class GenerationTests(unittest.TestCase):
    def test_generation_is_deterministic(self) -> None:
        cases = eb.benchmark_cases([53, 128], [16], ["add", "sqrt"])
        first = eb.generate_rows(7, 4, cases)
        second = eb.generate_rows(7, 4, cases)
        self.assertEqual(first, second)
        self.assertNotEqual(first, eb.generate_rows(8, 4, cases))

    def test_streams_are_independent_per_case(self) -> None:
        both = eb.generate_rows(7, 4, [eb.Case("binary", "add", 53), eb.Case("binary", "mul", 53)])
        alone = eb.generate_rows(7, 4, [eb.Case("binary", "mul", 53)])
        self.assertEqual([r for r in both if r.op == "mul"], alone)

    def test_binary_operands_are_exact_at_the_requested_precision(self) -> None:
        for row in eb.generate_rows(1, 16, [eb.Case("binary", "mul", 128)]):
            for text in (row.a, row.b):
                assert text is not None
                body = text.lstrip("-")
                self.assertTrue(body.startswith("0x"))
                mantissa_text, exponent_text = body[2:].split("p")
                mantissa = int(mantissa_text, 16)
                self.assertEqual(mantissa.bit_length(), 128)
                exponent = int(exponent_text)
                leading = exponent + 127
                self.assertTrue(-8 <= leading <= 8)

    def test_unary_and_positive_domains(self) -> None:
        sqrt_rows = eb.generate_rows(1, 32, [eb.Case("binary", "sqrt", 53)])
        self.assertTrue(all(r.b is None and not r.a.startswith("-") for r in sqrt_rows))
        ln_rows = eb.generate_rows(1, 32, [eb.Case("decimal_gda", "ln", 16)])
        self.assertTrue(all(r.b is None and not r.a.startswith("-") for r in ln_rows))

    def test_decimal_operands_have_exact_digits(self) -> None:
        for row in eb.generate_rows(1, 16, [eb.Case("decimal_gda", "div", 34)]):
            for text in (row.a, row.b):
                assert text is not None
                coefficient, exponent = text.lstrip("-").split("E")
                self.assertEqual(len(coefficient), 34)
                self.assertNotEqual(coefficient[0], "0")
                self.assertTrue(-2 <= int(exponent) + 33 <= 2)

    def test_file_format_lists_one_row_per_operand_set(self) -> None:
        cases = [eb.Case("binary", "add", 53), eb.Case("binary", "sqrt", 53)]
        text = eb.format_inputs(eb.generate_rows(3, 2, cases), 3, 2)
        lines = text.splitlines()
        self.assertTrue(lines[0].startswith("# external-baseline inputs v1 seed=3"))
        self.assertEqual(len(lines), 1 + 4)
        self.assertEqual(len(lines[1].split(" ")), 6)  # binary operation: two operands
        self.assertEqual(len(lines[3].split(" ")), 5)  # unary operation: one operand

    def test_cases_cover_the_specified_matrix(self) -> None:
        cases = eb.benchmark_cases()
        binary = {c for c in cases if c.kind == "binary"}
        decimal = {c for c in cases if c.kind == "decimal_gda"}
        self.assertEqual(len(binary), 7 * 5)
        self.assertEqual(len(decimal), 6 * 4)
        self.assertNotIn("sin", {c.op for c in decimal})
        self.assertEqual(eb.Case.parse("binary/add/53").id, "binary/add/53")


class PlanTests(unittest.TestCase):
    def test_first_side_alternates_and_orders_are_seeded(self) -> None:
        ids = [f"binary/add/{n}" for n in range(6)]
        plans = eb.plan_rounds(5, 6, ids)
        firsts = [p.first for p in plans]
        self.assertEqual(firsts.count("reference"), 3)
        self.assertEqual(firsts.count("floating"), 3)
        for earlier, later in zip(firsts, firsts[1:]):
            self.assertNotEqual(earlier, later)
        self.assertEqual(plans, eb.plan_rounds(5, 6, ids))
        for plan in plans:
            self.assertCountEqual(plan.case_order, ids)
        self.assertGreater(len({p.case_order for p in plans}), 1)


class StatisticsTests(unittest.TestCase):
    def test_median_and_percentile(self) -> None:
        self.assertEqual(eb.median([3.0, 1.0, 2.0]), 2.0)
        self.assertEqual(eb.median([4.0, 1.0, 2.0, 3.0]), 2.5)
        self.assertEqual(eb.percentile([0.0, 10.0], 0.25), 2.5)
        with self.assertRaises(ValueError):
            eb.median([])

    def test_mad_pct(self) -> None:
        self.assertEqual(eb.mad_pct([10.0, 10.0, 10.0]), 0.0)
        self.assertAlmostEqual(eb.mad_pct([9.0, 10.0, 11.0]), 10.0)

    @staticmethod
    def noisy_samples(seed: int, centre: float, rounds: int = 5, blocks: int = 20) -> eb.Samples:
        rng = random.Random(seed)
        return {r: [centre * (1.0 + rng.gauss(0.0, 0.01)) for _ in range(blocks)] for r in range(rounds)}

    def test_median_interval_brackets_the_median_and_is_seeded(self) -> None:
        samples = self.noisy_samples(1, 100.0)
        low, high = eb.bootstrap_median_ci(samples, "s", 300)
        self.assertLess(low, eb.median(eb.pooled(samples)))
        self.assertGreater(high, eb.median(eb.pooled(samples)))
        self.assertLess((high - low) / 100.0, 0.02)
        self.assertEqual((low, high), eb.bootstrap_median_ci(samples, "s", 300))

    def test_ratio_interval_recovers_a_known_ratio(self) -> None:
        slow = self.noisy_samples(2, 300.0)
        fast = self.noisy_samples(3, 100.0)
        low, high = eb.bootstrap_ratio_ci(slow, fast, "r", 400)
        self.assertLess(low, 3.0)
        self.assertGreater(high, 3.0)
        self.assertLess(high - low, 0.2)

    def test_ratio_pairs_rounds_so_shared_drift_cancels(self) -> None:
        # Both sides drift together by +-20% between rounds; the ratio stays 2.
        drift = [1.0, 1.2, 0.8, 1.1, 0.9]
        slow = {r: [200.0 * d] * 10 for r, d in enumerate(drift)}
        fast = {r: [100.0 * d] * 10 for r, d in enumerate(drift)}
        low, high = eb.bootstrap_ratio_ci(slow, fast, "d", 200)
        self.assertAlmostEqual(low, 2.0)
        self.assertAlmostEqual(high, 2.0)
        with self.assertRaises(ValueError):
            eb.bootstrap_ratio_ci({0: [1.0]}, {1: [1.0]}, "x", 10)

    def test_summary_and_noise_flag(self) -> None:
        quiet = eb.summarize(self.noisy_samples(4, 100.0), "q", 200, 10)
        self.assertFalse(eb.is_noisy(quiet))
        self.assertEqual(quiet.rounds, 5)
        self.assertEqual(quiet.blocks, 100)
        drifting = {r: [100.0 * (1.0 + 0.2 * r)] * 10 for r in range(5)}
        self.assertTrue(eb.is_noisy(eb.summarize(drifting, "d", 200, 10)))


class ReductionTests(unittest.TestCase):
    def test_reference_lines_become_ns_per_operation(self) -> None:
        collected = eb.Collected()
        events = [
            {"type": "calibration", "case": "binary/add/53", "iterations": 100},
            {"type": "observation", "case": "binary/add/53", "phase": "exploratory",
             "iterations": 100, "ops_per_iteration": 8, "elapsed_us": 5000.0},
            {"type": "observation", "case": "binary/add/53", "phase": "confirmatory",
             "iterations": 100, "ops_per_iteration": 8, "elapsed_us": 8000.0},
        ]  # fmt: skip
        eb.add_reference_events(collected, 0, events)
        self.assertEqual(collected.reference, {"binary/add/53": {0: [10000.0]}})  # 8000 us / 800 ops
        self.assertEqual(collected.reference_iterations, {"binary/add/53": 100})

    def test_floating_observation_is_already_per_iteration(self) -> None:
        collected = eb.Collected()
        events = [
            {"type": "observation", "case": "external/binary/add", "scale": "53bit",
             "phase": "confirmatory", "iterations": 2000, "elapsed_us": 1.6, "valid": True},
            {"type": "observation", "case": "external/decimal_gda/ln", "scale": "16digit",
             "phase": "exploratory", "iterations": 5, "elapsed_us": 9.0, "valid": True},
            {"type": "validation", "case": "external/binary/add", "scale": "53bit", "status": "valid"},
            {"type": "validation", "case": "external/binary/add", "scale": "53bit", "status": "invalid"},
            {"type": "summary"},
        ]  # fmt: skip
        eb.add_floating_events(collected, 3, events)
        self.assertEqual(collected.floating, {"binary/add/53": {3: [200.0]}})  # 1.6 us / 8 operations
        self.assertEqual(collected.floating_validation, {"binary/add/53": (1, 2)})

    def test_reference_blocks_become_pairs_and_raw_samples_use_the_case_lines_only(self) -> None:
        collected = eb.Collected()

        def line(variant: str, block: int, us: float, null_first: bool) -> dict[str, object]:
            return {"type": "observation", "case": "binary/add/53", "variant": variant, "null_first": null_first,
                    "phase": "confirmatory", "block": block, "iterations": 1000, "ops_per_iteration": 8,
                    "elapsed_us": us}  # fmt: skip

        events = [
            {"type": "calibration", "case": "binary/add/53", "variant": "null", "iterations": 9},
            {"type": "calibration", "case": "binary/add/53", "variant": "case", "iterations": 7},
            line("case", 0, 40.0, False), line("null", 0, 8.0, False),
            line("case", 1, 48.0, True), line("null", 1, 16.0, True),
            {"type": "observation", "case": "binary/add/53", "variant": "case", "null_first": False,
             "phase": "exploratory", "block": 0, "iterations": 1000, "ops_per_iteration": 8, "elapsed_us": 1.0},
        ]  # fmt: skip
        eb.add_reference_events(collected, 2, events)
        self.assertEqual(collected.reference, {"binary/add/53": {2: [5.0, 6.0]}})
        self.assertEqual(collected.reference_iterations, {"binary/add/53": 7})
        self.assertEqual(
            collected.reference_pairs,
            {"binary/add/53": {2: [stats.Pair(5.0, 1.0, False), stats.Pair(6.0, 2.0, True)]}},
        )

    def test_floating_blocks_become_pairs_in_line_order(self) -> None:
        collected = eb.Collected()

        def line(implementation: str, block_id: int, us: float, phase: str = "confirmatory") -> dict[str, object]:
            return {"type": "observation", "case": "external/binary/add", "scale": "53bit", "implementation": implementation,
                    "phase": phase, "block_id": block_id, "iterations": 100, "elapsed_us": us, "valid": True}  # fmt: skip

        events = [
            line("floating", 3, 3.2), line("null", 3, 0.8),  # the case ran first
            line("null", 4, 0.8), line("floating", 4, 4.0),  # the null ran first
            line("floating", 0, 9.0, "exploratory"), line("null", 0, 9.0, "exploratory"),
        ]  # fmt: skip
        eb.add_floating_events(collected, 1, events)
        self.assertEqual(collected.floating, {"binary/add/53": {1: [400.0, 500.0]}})
        self.assertEqual(
            collected.floating_pairs,
            {"binary/add/53": {1: [stats.Pair(400.0, 100.0, False), stats.Pair(500.0, 100.0, True)]}},
        )

    def test_invalid_floating_observation_is_an_error(self) -> None:
        event = {"type": "observation", "case": "external/binary/add", "scale": "53bit",
                 "phase": "confirmatory", "iterations": 1, "elapsed_us": 1.0, "valid": False}  # fmt: skip
        with self.assertRaises(ValueError):
            eb.add_floating_events(eb.Collected(), 0, [event])

    def test_parse_jsonl_with_and_without_marker(self) -> None:
        text = 'noise\nMAREMARK_JSONL={"a": 1}\nEXTBENCH_FAILED=0\n'
        self.assertEqual(eb.parse_jsonl(text, eb.EVENT_MARKER), [{"a": 1}])
        self.assertEqual(eb.parse_jsonl('{"b": 2}\n\n'), [{"b": 2}])

    @staticmethod
    def fill(collected: eb.Collected, case: str, floating: tuple[float, float], reference: tuple[float, float],
             rounds: int = 2, blocks: int = 4) -> None:  # fmt: skip
        """Constant pairs `(case ns, null ns)` on both sides, the null running first in every other block."""
        for side, (case_ns, null_ns), samples, pairs in (
            ("floating", floating, collected.floating, collected.floating_pairs),
            ("reference", reference, collected.reference, collected.reference_pairs),
        ):
            for round_index in range(rounds):
                block = [stats.Pair(case_ns, null_ns, j % 2 == 1) for j in range(blocks)]
                pairs.setdefault(case, {})[round_index] = block
                samples.setdefault(case, {})[round_index] = [pair.case_ns for pair in block]
        collected.floating_iterations[case] = 11
        collected.reference_iterations[case] = 22

    PROTOCOL = eb.Protocol(1, 1.0, 1.0, 1, 10, 10.0, 1, 4, 2, 100)

    def test_end_to_end_reduction_and_table(self) -> None:
        collected = eb.Collected()
        self.fill(collected, "binary/add/53", floating=(209.0, 9.0), reference=(10.0, 1.0))
        self.fill(collected, "binary/sqrt/53", floating=(100.0, 10.0), reference=(50.0, 5.0))
        results = eb.reduce_results(collected, self.PROTOCOL, 1)
        self.assertEqual([r.case for r in results], ["binary/add/53", "binary/sqrt/53"])
        add, sqrt = results
        self.assertEqual(add.ratio_raw.ratio, 20.9)
        self.assertEqual(add.ratio_net.ratio, 200.0 / 9.0)
        self.assertEqual(sqrt.ratio_raw.ratio, 2.0)
        self.assertEqual(sqrt.ratio_net.ratio, 2.0)
        self.assertEqual((add.status, sqrt.status), (stats.NOT_MET, stats.MET))
        self.assertEqual(add.floating.net.net_ns, 200.0)
        self.assertEqual(add.reference.null.median_ns, 1.0)
        self.assertEqual((add.floating.raw.iterations, add.reference.raw.iterations), (11, 22))
        text = eb.render_markdown(results)
        self.assertIn("1 of 2 cases meet the target", text)
        self.assertIn("Net ratio floating / MPFR", text)
        self.assertIn("| add | 22.22 [22.22, 22.22] |", text)
        self.assertIn("| sqrt | 2.00 [2.00, 2.00] met |", text)  # net table
        self.assertIn("| sqrt | 2.00 [2.00, 2.00] |", text)  # raw table
        self.assertIn("Null time per operation", text)

    def test_a_case_without_pairs_is_an_error(self) -> None:
        collected = eb.Collected()
        collected.floating["binary/add/53"] = {0: [1.0]}
        collected.reference["binary/add/53"] = {0: [1.0]}
        with self.assertRaises(ValueError):
            eb.reduce_results(collected, self.PROTOCOL, 1)

    def test_unresolved_case_shows_its_raw_verdict_and_is_never_met(self) -> None:
        collected = eb.Collected()
        # the reference net is zero: its case blocks cost what its null blocks cost
        self.fill(collected, "binary/add/53", floating=(40.0, 9.0), reference=(1.0, 1.0))
        (result,) = eb.reduce_results(collected, self.PROTOCOL, 1)
        self.assertEqual((result.status, result.reason), (stats.UNRESOLVED, stats.REASON_REFERENCE_ZERO))
        self.assertEqual(result.raw_status, stats.NOT_MET)
        self.assertEqual(eb.net_cell(result), "unresolved, raw 40.00 not met")
        self.assertFalse(result.order)
        text = eb.render_markdown([result])
        self.assertIn("0 of 1 cases meet the target", text)
        self.assertIn("1 are unresolved", text)
        self.assertIn("`binary/add/53` (reference net not above zero)", text)

    def test_flags_and_borderline_marks_are_shown(self) -> None:
        collected = eb.Collected()
        self.fill(collected, "binary/add/53", floating=(40.0, 9.0), reference=(11.0, 1.0))
        (result,) = eb.reduce_results(collected, self.PROTOCOL, 1)
        flagged = eb.CaseResult(**{**asdict(result), "drift": True, "order": True,
                                   "reference": result.reference, "floating": result.floating,
                                   "ratio_raw": result.ratio_raw, "ratio_net": result.ratio_net})  # fmt: skip
        self.assertTrue(eb.net_cell(flagged).endswith(" d o"))

    def test_number_formatting(self) -> None:
        self.assertEqual(eb.format_ns(12.34), "12.3 ns")
        self.assertEqual(eb.format_ns(12340.0), "12.3 us")
        self.assertEqual(eb.format_ns(12.34e6), "12.3 ms")
        self.assertEqual(eb.format_ratio(3.14159), "3.14")
        self.assertEqual(eb.format_ratio(1234.5), "1234")


class ComparisonTests(unittest.TestCase):
    @staticmethod
    def summary(ratios: dict[str, tuple[float, float, float]]) -> dict[str, object]:
        return {
            "schema": eb.SCHEMA_V1,
            "cases": [{"case": c, "ratio": {"ratio": r, "ci_low": lo, "ci_high": hi}} for c, (r, lo, hi) in ratios.items()],
        }

    @staticmethod
    def summary_v2(
        net: dict[str, tuple[float, float, float]], raw: dict[str, tuple[float, float, float]], unresolved: tuple[str, ...] = ()
    ) -> dict[str, object]:
        def entry(case: str) -> dict[str, object]:
            return {
                "case": case,
                "status": stats.UNRESOLVED if case in unresolved else stats.NOT_MET,
                "ratio_net": {"ratio": net[case][0], "ci_low": net[case][1], "ci_high": net[case][2]},
                "ratio_raw": {"ratio": raw[case][0], "ci_low": raw[case][1], "ci_high": raw[case][2]},
            }

        return {"schema": eb.SCHEMA, "protocol": {"floating_configuration": "native"}, "cases": [entry(c) for c in net]}

    def test_verdicts_follow_interval_overlap(self) -> None:
        old = self.summary({"a": (10.0, 9.0, 11.0), "b": (10.0, 9.0, 11.0), "c": (10.0, 9.0, 11.0), "d": (1.0, 1.0, 1.0)})
        new = self.summary({"a": (15.0, 14.0, 16.0), "b": (5.0, 4.0, 6.0), "c": (10.5, 9.8, 11.5), "e": (1.0, 1.0, 1.0)})
        changes = {c.case: c for c in eb.compare_summaries(old, new)}
        self.assertEqual(set(changes), {"a", "b", "c"})
        self.assertEqual(changes["a"].verdict, "slower")
        self.assertEqual(changes["b"].verdict, "faster")
        self.assertEqual(changes["c"].verdict, "same")
        self.assertAlmostEqual(changes["a"].change_pct, 50.0)
        self.assertIn("| `a` | 10.00 | 15.00 | +50.0% | slower | raw |", eb.render_changes(list(changes.values())))

    def test_two_v2_summaries_compare_their_net_ratios_unless_a_case_is_unresolved(self) -> None:
        net_old = {"a": (8.0, 7.5, 8.5), "b": (8.0, 7.5, 8.5)}
        net_new = {"a": (4.0, 3.5, 4.5), "b": (4.0, 3.5, 4.5)}
        raw_old = {"a": (9.0, 8.5, 9.5), "b": (9.0, 8.5, 9.5)}
        raw_new = {"a": (8.9, 8.4, 9.4), "b": (8.9, 8.4, 9.4)}
        old = self.summary_v2(net_old, raw_old)
        new = self.summary_v2(net_new, raw_new, unresolved=("b",))
        changes = {c.case: c for c in eb.compare_summaries(old, new)}
        self.assertEqual((changes["a"].basis, changes["a"].verdict), ("net", "faster"))
        self.assertEqual((changes["b"].basis, changes["b"].verdict), ("raw", "same"))  # one side unresolved: raw on both

    def test_a_v1_against_a_v2_summary_compares_raw_ratios(self) -> None:
        old = self.summary({"a": (9.0, 8.5, 9.5)})
        new = self.summary_v2({"a": (4.0, 3.5, 4.5)}, {"a": (9.2, 8.7, 9.7)})
        (change,) = eb.compare_summaries(old, new)
        self.assertEqual((change.basis, change.verdict, change.new), ("raw", "same", 9.2))

    def test_the_configuration_of_a_summary(self) -> None:
        self.assertEqual(eb.summary_configuration({"schema": eb.SCHEMA_V1}), "native")
        self.assertEqual(eb.summary_configuration({"schema": eb.SCHEMA, "protocol": {"floating_configuration": "portable"}}), "portable")


class QuietGateTests(unittest.TestCase):
    def test_foreign_cpu_excludes_own_process_tree(self) -> None:
        rows = [(10, 1, 1.0), (11, 10, 99.0), (12, 11, 98.0), (20, 1, 40.0), (21, 20, 30.0)]
        self.assertEqual(eb.foreign_cpu_pct(rows, 10), 1.0 + 40.0 + 30.0 - 1.0)

    def test_sampling_runs(self) -> None:
        self.assertGreaterEqual(eb.sample_foreign_cpu(), 0.0)


class ProtocolTests(unittest.TestCase):
    def test_both_sides_receive_the_same_numbers(self) -> None:
        protocol = eb.PRESETS["standard"]
        args = eb.c_protocol_args(protocol)
        env = eb.moon_protocol_env(protocol)
        self.assertEqual(float(args[args.index("--target-batch-us") + 1]), float(env["EXTBENCH_TARGET_BATCH_US"]))
        self.assertEqual(int(args[args.index("--confirmatory") + 1]), int(env["EXTBENCH_CONFIRMATORY"]))
        self.assertEqual(int(args[args.index("--max-batch-iterations") + 1]), int(env["EXTBENCH_MAX_BATCH"]))

    def test_moon_environment_drops_the_stale_shadow(self) -> None:
        import os

        old = os.environ["PATH"]
        os.environ["PATH"] = "/tmp/qed-moon-latest/bin" + os.pathsep + old
        try:
            self.assertNotIn("qed-moon-latest", eb.moon_environment()["PATH"])
        finally:
            os.environ["PATH"] = old


class PublishNameTests(unittest.TestCase):
    def publish(self, version: str | None, configuration: str = "native") -> tuple[list[str], str]:
        import argparse
        import contextlib
        import io
        import json
        import tempfile
        from pathlib import Path
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            out = root / "out"
            out.mkdir()
            document = {"schema": eb.SCHEMA, "protocol": {"floating_configuration": configuration, "criterion_applies": True, "target": "native"}, "cases": []}
            (out / "results.json").write_text(json.dumps(document), encoding="utf-8")
            (out / "results.md").write_text("# results\n", encoding="utf-8")
            (out / "samples.json").write_text('{"schema": "x"}\n', encoding="utf-8")
            (root / "library").mkdir()
            (root / "library" / "moon.mod").write_text('name = "x"\nversion = "9.9.9"\n', encoding="utf-8")
            page = root / "doc" / "manual" / "performance" / "external.md"
            page.parent.mkdir(parents=True)
            start, end = eb.page_markers(configuration)
            page.write_text(f"before\n{start}\nold tables\n{end}\nafter\n", encoding="utf-8")
            with (
                patch.object(eb, "SUMMARY_DIR", root / "summaries"),
                patch.object(eb, "REPO_ROOT", root),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                eb.command_publish(argparse.Namespace(out=out, version=version))
            return sorted(path.name for path in (root / "summaries").iterdir()), page.read_text(encoding="utf-8")

    def test_publish_rejects_stale_summaries_before_writing(self) -> None:
        with TemporaryDirectory() as directory:
            out = Path(directory)
            args = eb.build_parser().parse_args(["publish", "--out", directory])
            (out / "round-0").mkdir()
            raw = out / "round-0/floating.log"
            raw.write_bytes(b"previous")
            meta = {"measurement_protocol": {"rounds": 1}, "moon_native_build": {"strip": False}}
            summary = {"meta": meta, "raw_sha256": eb.raw_checksums(out)}
            (out / "results.json").write_text(json.dumps(summary), encoding="utf-8")
            with mock.patch.object(eb, "SUMMARY_DIR", out / "published"):
                (out / "machine.json").write_text("{}", encoding="utf-8")
                with self.assertRaisesRegex(RuntimeError, "machine.json changed"):
                    eb.command_publish(args)
                (out / "machine.json").write_text(json.dumps(meta), encoding="utf-8")
                with self.assertRaisesRegex(RuntimeError, "incomplete raw rounds"):
                    eb.command_publish(args)
                raw.write_bytes(b"different")
                with self.assertRaisesRegex(RuntimeError, "raw rounds changed"):
                    eb.command_publish(args)
                self.assertFalse(eb.SUMMARY_DIR.exists())

    def test_replay_preserves_old_rounds_and_publish_checks_both_outputs(self) -> None:
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "round-0").mkdir()
            raw = root / "round-0/reference.jsonl"
            raw.write_bytes(b"original")
            meta = {"timestamp_utc": "2026-11-18T00:00:00Z"}
            summary = {"meta": meta, "raw_sha256": eb.raw_checksums(root)}
            (root / "results.json").write_text(json.dumps(summary), encoding="utf-8")
            (root / "round-1").mkdir()
            (root / "round-1/reference.jsonl").write_bytes(b"new round")
            eb.check_reduced_rounds(root, meta)
            raw.write_bytes(b"modified")
            for command in ("run", "report"):
                args = eb.build_parser().parse_args([command, "--out", directory] + (["--resume"] if command == "run" else []))
                (root / "machine.json").write_text(json.dumps(meta), encoding="utf-8")
                with self.assertRaisesRegex(RuntimeError, "raw rounds changed"):
                    args.func(args)
            document = {"meta": meta, "reduced_sha256": eb.reduced_checksums("samples", "tables")}
            for name, content in (("samples.json", "samples"), ("results.md", "tables")):
                (root / name).write_text(content, encoding="utf-8")
            self.assertEqual(eb.publication_inputs(root, document), ("samples", "tables"))
            for name in ("samples.json", "results.md"):
                path = root / name
                original = path.read_bytes()
                path.write_bytes(b"mixed")
                with self.assertRaisesRegex(RuntimeError, "samples or tables"):
                    eb.publication_inputs(root, document)
                path.write_bytes(original)

    def test_the_names_follow_the_explicit_version_and_the_configuration(self) -> None:
        names, _ = self.publish("0.12.0", "portable")
        self.assertEqual(names, ["samples-0.12.0-portable.json.gz", "summary-0.12.0-portable.json", "summary-portable.md"])

    def test_the_summary_name_defaults_to_the_manifest_version(self) -> None:
        names, _ = self.publish(None)  # the temporary repository declares version 9.9.9
        self.assertEqual(names, ["samples-9.9.9-native.json.gz", "summary-9.9.9-native.json", "summary-native.md"])

    def test_publish_replaces_the_generated_tables_of_the_page(self) -> None:
        _, page = self.publish("0.12.0")
        self.assertEqual(page, "before\n<!-- external-baseline:native:start -->\n\n# results\n\n<!-- external-baseline:native:end -->\nafter\n")

    def test_each_marked_table_exists_once_on_the_manual_page(self) -> None:
        page = (eb.REPO_ROOT / "doc/manual/performance/external.md").read_text(encoding="utf-8")
        for name in ("native", "native-portable", "js", "wasm"):
            for marker in eb.page_markers(name):
                self.assertEqual(page.count(marker), 1, marker)

    def test_the_stored_baseline_is_the_published_release_summary(self) -> None:
        self.assertEqual(eb.STORED_SUMMARY.name, "summary-0.11.0.json")
        self.assertTrue(eb.STORED_SUMMARY.is_file())

    def test_page_markers_and_configuration_names(self) -> None:
        self.assertEqual(eb.page_markers("native"), ("<!-- external-baseline:native:start -->", "<!-- external-baseline:native:end -->"))
        for bad in ("", "Native", "native build", "-x"):
            with self.assertRaises(ValueError):
                eb.valid_configuration(bad)
        with self.assertRaises(ValueError):
            eb.replace_page_tables("no markers", "native", "t")
        with self.assertRaises(ValueError):
            start, end = eb.page_markers("native")
            eb.replace_page_tables(f"{start}{end}{start}{end}", "native", "t")

    def test_moon_environment_arguments(self) -> None:
        self.assertEqual(eb.parse_environment(["A=1", "B=x=y", "C="]), {"A": "1", "B": "x=y", "C": ""})
        for bad in (["A"], ["=1"], ["A=1", "A=2"]):
            with self.assertRaises(ValueError):
                eb.parse_environment(bad)


class SamplesTests(unittest.TestCase):
    def collected(self) -> eb.Collected:
        collected = eb.Collected()
        ReductionTests.fill(collected, "binary/add/53", floating=(40.0, 9.0), reference=(5.0, 0.5), rounds=3, blocks=5)
        ReductionTests.fill(collected, "decimal_gda/mul/16", floating=(70.0, 9.0), reference=(20.0, 0.5), rounds=3, blocks=5)
        return collected

    def test_samples_round_trip(self) -> None:
        import json

        collected = self.collected()
        document = json.loads(json.dumps(eb.samples_document(collected)))
        loaded = eb.load_samples(document)
        self.assertEqual(loaded.floating_pairs, collected.floating_pairs)
        self.assertEqual(loaded.reference_pairs, collected.reference_pairs)
        self.assertEqual(loaded.floating, collected.floating)
        self.assertEqual((loaded.floating_iterations, loaded.reference_iterations), (collected.floating_iterations, collected.reference_iterations))
        with self.assertRaises(ValueError):
            eb.load_samples({"schema": "other"})

    def test_a_summary_is_recomputed_exactly_from_its_samples(self) -> None:
        import json

        protocol = eb.Protocol(1, 1.0, 1.0, 1, 10, 10.0, 1, 5, 3, 100)
        collected = self.collected()
        summary = eb.summary_document(eb.reduce_results(collected, protocol, 7), {"order_seed": 7}, protocol, "portable")
        samples = json.loads(json.dumps(eb.samples_document(collected)))
        summary = json.loads(json.dumps(summary))
        recomputed = [json.loads(json.dumps(asdict(r))) for r in eb.recompute(samples, summary)]
        self.assertEqual(recomputed, summary["cases"])
        self.assertEqual(summary["protocol"]["floating_configuration"], "portable")
        self.assertEqual(summary["protocol"]["method"], stats.METHOD_VERSION)
        self.assertEqual(summary["protocol"]["width_bound"], 1.25)
        self.assertEqual(summary["protocol"]["pairs_per_round"], 5)
        self.assertEqual(summary["schema"], "external-baseline-v2")

    def test_gzip_output_is_deterministic(self) -> None:
        import tempfile
        from pathlib import Path

        with tempfile.TemporaryDirectory() as directory:
            first, second = Path(directory) / "a.gz", Path(directory) / "b.gz"
            eb.write_gzip(first, "same text\n")
            eb.write_gzip(second, "same text\n")
            self.assertEqual(first.read_bytes(), second.read_bytes())


class QuickCheckTests(unittest.TestCase):
    def test_stored_medians_read_a_published_summary(self) -> None:
        summary = {"schema": eb.SCHEMA_V1, "cases": [
            {"case": "binary/add/53", "reference": {"median_ns": 4.0}, "floating": {"median_ns": 100.0}},
            {"case": "decimal_gda/ln/16", "reference": {"median_ns": 10000.0}, "floating": {"median_ns": 200000.0}},
        ]}  # fmt: skip
        self.assertEqual(
            eb.stored_medians(summary),
            {"binary/add/53": (4.0, 100.0), "decimal_gda/ln/16": (10000.0, 200000.0)},
        )

    def test_stored_medians_read_a_v2_summary(self) -> None:
        summary = {"schema": eb.SCHEMA, "cases": [
            {"case": "binary/add/53", "reference": {"raw": {"median_ns": 4.0}}, "floating": {"raw": {"median_ns": 100.0}}},
        ]}  # fmt: skip
        self.assertEqual(eb.stored_medians(summary), {"binary/add/53": (4.0, 100.0)})

    def test_rows_flag_cells_above_the_target_and_order_by_case(self) -> None:
        stored = {"binary/add/53": (4.0, 100.0), "binary/exp/53": (500.0, 30000.0), "binary/add/128": (6.0, 120.0)}
        floating = {"binary/exp/53": 2500.0, "binary/add/53": 50.0, "binary/add/128": 30.0, "binary/ln/53": 1.0}
        rows = eb.quick_rows(floating, stored, 10.0)
        self.assertEqual([row[0] for row in rows], ["binary/add/53", "binary/add/128", "binary/exp/53"])
        by_case = {row[0]: row for row in rows}
        self.assertEqual(by_case["binary/add/53"][3:], ["12.5", "25.0", ">10x"])
        self.assertEqual(by_case["binary/add/128"][3:], ["5.0", "20.0", "ok"])
        self.assertEqual(by_case["binary/exp/53"][3:], ["5.0", "60.0", "ok"])

    def test_render_aligns_columns(self) -> None:
        text = eb.render_quick(eb.quick_rows({"binary/add/53": 50.0}, {"binary/add/53": (4.0, 100.0)}, 10.0))
        lines = text.splitlines()
        self.assertEqual(len(lines), 2)
        self.assertTrue(lines[0].startswith("case"))
        self.assertIn("binary/add/53", lines[1])


class RuntimeTests(unittest.TestCase):
    PROTOCOL = eb.Protocol(1, 1.0, 1.0, 1, 10, 10.0, 1, 4, 2, 100)

    def collected(self, floating: tuple[float, float], reference: tuple[float, float]) -> eb.Collected:
        collected = eb.Collected()
        ReductionTests.fill(collected, "binary/add/53", floating=floating, reference=reference, rounds=3, blocks=6)
        return collected

    def summary_and_samples(self, configuration: str, target: str, floating: tuple[float, float], sha: str = "abc") -> tuple[dict[str, object], dict[str, object]]:
        import json

        collected = self.collected(floating, (5.0, 0.5))
        protocol = eb.Protocol(1, 1.0, 1.0, 1, 10, 10.0, 1, 6, 3, 100)
        criterion = eb.criterion_for(configuration, target)
        rules = stats.Rules(target=criterion.target_ratio, limit=criterion.limit_ratio)
        results = eb.reduce_results(collected, protocol, 7, rules, configuration, criterion.applies)
        summary = eb.summary_document(results, {"order_seed": 7, "inputs_sha256": sha}, protocol, configuration, rules, target, criterion)
        return json.loads(json.dumps(summary)), json.loads(json.dumps(eb.samples_document(collected)))

    def test_targets_and_configurations(self) -> None:
        self.assertEqual([eb.default_configuration(t) for t in eb.TARGETS], ["native", "wasm", "js"])
        for bad in ("wasm-gc", "native-portable", ""):
            with self.assertRaises(ValueError):
                eb.valid_target(bad)
        command = eb.moon_command(target="js")
        self.assertEqual(command[command.index("--target") + 1], "js")
        self.assertEqual(eb.moon_command()[eb.moon_command().index("--target") + 1], "native")
        self.assertEqual(eb.runtime_versions("native"), {})

    def test_the_table_of_criteria(self) -> None:
        # Maintainer, 2026-11-21: native at most 3; wasm and js expected within 5, at most 10 (bounds as data).
        for configuration in ("native", "native-portable"):
            criterion = eb.CRITERIA[configuration]
            self.assertEqual((criterion.judged, criterion.target_ratio, criterion.limit_ratio, criterion.applies), (eb.JUDGED_REFERENCE, 3.0, 3.0, True))
        for configuration in ("wasm", "js"):
            criterion = eb.CRITERIA[configuration]
            self.assertEqual((criterion.judged, criterion.target_ratio, criterion.limit_ratio, criterion.applies), (eb.JUDGED_REFERENCE, 5.0, 10.0, True))
        self.assertEqual(eb.criterion_for("wasm", "wasm"), eb.CRITERIA["wasm"])
        self.assertEqual(eb.criterion_for("my-js-experiment", "js"), eb.CRITERIA["js"])  # a custom name takes the row of its target
        self.assertEqual(eb.criterion_for("my-native-experiment", "native"), eb.CRITERIA["native"])
        self.assertFalse(eb.Criterion(eb.JUDGED_NONE, 3.0, 3.0).applies)
        for bad in (("other", 3.0, 3.0), (eb.JUDGED_REFERENCE, 0.0, 1.0), (eb.JUDGED_REFERENCE, -1.0, 3.0), (eb.JUDGED_REFERENCE, 5.0, 3.0)):
            with self.assertRaises(ValueError):
                eb.Criterion(*bad)

    def test_a_runtime_summary_has_two_bounds(self) -> None:
        summary, samples = self.summary_and_samples("wasm", "wasm", (130.0, 40.0))  # net ratio 20: above the limit
        self.assertEqual(
            (summary["protocol"]["target"], summary["protocol"]["criterion_applies"], summary["protocol"]["criterion_judged"]),
            ("wasm", True, "reference"),
        )
        self.assertEqual((summary["protocol"]["target_ratio"], summary["protocol"]["limit_ratio"]), (5.0, 10.0))
        (case,) = summary["cases"]
        self.assertAlmostEqual(case["ratio_net"]["ratio"], 90.0 / 4.5)
        self.assertEqual(case["status"], stats.NOT_MET)
        recomputed = eb.recompute(samples, summary)
        self.assertEqual(recomputed[0].status, stats.NOT_MET)
        text = eb.render_markdown(recomputed, summary["protocol"])
        self.assertIn("0 of 1 cases meet the target (the upper end of the interval of the net ratio is at most 5), 0 are tolerated (above 5 and at most 10), 1 are not met (above 10)", text)
        self.assertIn('"tolerated": above 5 and at most 10', text)
        self.assertIn("`floating` runs on `wasm` and the reference process is native", text)
        self.assertIn("diagnostic of the cost of the runtime", text)

    def test_the_three_statuses_of_a_runtime(self) -> None:
        expected = {(30.0, 10.0): stats.MET, (71.5, 40.0): stats.TOLERATED, (130.0, 40.0): stats.NOT_MET}  # net ratios 4.4, 7.0, 20
        for floating, status in expected.items():
            summary, samples = self.summary_and_samples("js", "js", floating)
            self.assertEqual(summary["cases"][0]["status"], status, floating)
            recomputed = eb.recompute(samples, summary)
            self.assertEqual(recomputed[0].status, status)
            text = eb.render_markdown(recomputed, summary["protocol"])
            self.assertIn(f"{1 if status == stats.TOLERATED else 0} are tolerated", text)
            if status == stats.TOLERATED:
                self.assertIn(" tolerated", eb.net_cell(recomputed[0]))
        native, _ = self.summary_and_samples("native", "native", (71.5, 40.0))  # the same ratio 7 is above 3 on native
        self.assertEqual(native["cases"][0]["status"], stats.NOT_MET)
        self.assertNotIn("tolerated", eb.render_markdown(eb.recompute(*reversed(self.summary_and_samples("native", "native", (71.5, 40.0)))), native["protocol"]))

    def test_a_configuration_marked_none_has_no_verdict(self) -> None:
        from unittest.mock import patch

        with patch.dict(eb.CRITERIA, {"wasm": eb.Criterion(eb.JUDGED_NONE, 3.0, 3.0)}):
            summary, samples = self.summary_and_samples("wasm", "wasm", (130.0, 40.0))
            self.assertEqual((summary["protocol"]["criterion_applies"], summary["protocol"]["criterion_judged"]), (False, "none"))
            (case,) = summary["cases"]
            self.assertEqual((case["status"], case["raw_status"], case["borderline"]), (stats.NOT_APPLICABLE, stats.NOT_APPLICABLE, False))
            text = eb.render_markdown(eb.recompute(samples, summary), summary["protocol"])
            self.assertNotIn(" met", text)
            self.assertNotIn("cases meet the target", text)
            self.assertIn("no verdict", text)
            self.assertIn("Net ratio of `floating` on this runtime to the native MPFR", text)

    def test_the_bound_comes_from_the_table(self) -> None:
        from unittest.mock import patch

        with patch.dict(eb.CRITERIA, {"wasm": eb.Criterion(eb.JUDGED_REFERENCE, 25.0, 25.0)}):
            summary, _ = self.summary_and_samples("wasm", "wasm", (130.0, 40.0))
        self.assertEqual(summary["protocol"]["target_ratio"], 25.0)
        self.assertEqual(summary["cases"][0]["status"], stats.MET)  # 20 is within 25

    def test_a_native_summary_keeps_its_verdict(self) -> None:
        summary, _ = self.summary_and_samples("native-portable", "native", (30.0, 9.0))
        self.assertTrue(summary["protocol"]["criterion_applies"])
        self.assertIn(summary["cases"][0]["status"], (stats.MET, stats.NOT_MET, stats.UNRESOLVED))

    def test_the_warm_flag_is_shown(self) -> None:
        collected = eb.Collected()
        for side, pairs, samples in (("f", collected.floating_pairs, collected.floating), ("r", collected.reference_pairs, collected.reference)):
            cooling = {r: [stats.Pair(30.0 + 6.0 * (2 - j // 4) if side == "f" else 5.0, 10.0 if side == "f" else 0.5, False) for j in range(12)] for r in range(3)}
            pairs["binary/add/53"] = cooling
            samples["binary/add/53"] = {r: [p.case_ns for p in block] for r, block in cooling.items()}
        protocol = eb.Protocol(1, 1.0, 1.0, 1, 10, 10.0, 1, 12, 3, 100)
        (result,) = eb.reduce_results(collected, protocol, 1)
        self.assertTrue(result.warm)
        self.assertTrue(eb.net_cell(result).endswith(" w"))
        self.assertIn("`w`:", eb.render_markdown([result]))

    def test_the_ratio_between_two_configurations_and_its_guards(self) -> None:
        wasm, wasm_samples = self.summary_and_samples("wasm", "wasm", (130.0, 40.0))
        portable, portable_samples = self.summary_and_samples("native-portable", "native", (50.0, 10.0))
        (row,) = eb.relative_rows(wasm_samples, wasm, portable_samples, portable)
        self.assertEqual(row.case, "binary/add/53")
        self.assertAlmostEqual(row.ratio.ratio, 90.0 / 40.0)  # (130 - 40) over (50 - 10)
        text = eb.render_relative([row], "wasm", "native-portable")
        self.assertIn("Ratio of `wasm` to `native-portable`", text)
        self.assertIn("| add | 2.25 [", text)
        other_inputs, other_samples = self.summary_and_samples("native-portable", "native", (50.0, 10.0), sha="zzz")
        with self.assertRaises(ValueError):
            eb.relative_rows(wasm_samples, wasm, other_samples, other_inputs)
        with self.assertRaises(ValueError):
            eb.relative_rows(wasm_samples, wasm, wasm_samples, wasm)  # the same configuration
        changed = dict(portable)
        changed["protocol"] = {**portable["protocol"], "resamples": 7}
        with self.assertRaises(ValueError):
            eb.relative_rows(wasm_samples, wasm, portable_samples, changed)

    def test_the_warmup_experiment_uses_the_cases_of_the_design_page(self) -> None:
        self.assertEqual(eb.WARMUP_CASES, ("binary/add/53", "binary/mul/512", "binary/ln/2048", "decimal_gda/add/34"))
        parsed = eb.build_parser().parse_args(["warmup", "--target", "js"])
        self.assertEqual((parsed.warmups_us, parsed.repeats, parsed.blocks, parsed.limit), ([5000.0, 50000.0, 200000.0, 1000000.0, 3000000.0], 3, 60, 2.0))
        self.assertEqual(parsed.cases, list(eb.WARMUP_CASES))

    def test_choose_warmup_takes_the_smallest_stable_value(self) -> None:
        self.assertEqual(eb.choose_warmup({5000: [9.0, 1.0], 50000: [3.0, 1.0], 200000: [1.5, 0.5], 1000000: [0.2]}), 200000)
        self.assertEqual(eb.choose_warmup({5000: [2.0], 50000: [2.5]}, limit_pct=2.0), 5000)
        self.assertIsNone(eb.choose_warmup({5000: [9.0], 50000: [4.0]}))
        self.assertIsNone(eb.choose_warmup({}))

    def test_versions_sort_as_numbers(self) -> None:
        names = ["0.9.0", "0.12.0", "0.12.0-rc.1", "0.10.2"]
        self.assertEqual(max(names, key=eb.version_key), "0.12.0")
        self.assertEqual(sorted(names, key=eb.version_key), ["0.9.0", "0.10.2", "0.12.0-rc.1", "0.12.0"])


class PageCompositionTests(unittest.TestCase):
    def publish_files(self, root: "Path", version: str, with_portable: bool) -> None:
        import json

        runtime = RuntimeTests()
        wasm, wasm_samples = runtime.summary_and_samples("wasm", "wasm", (130.0, 40.0))
        (root / eb.summary_name(version, "wasm")).write_text(json.dumps(wasm), encoding="utf-8")
        eb.write_gzip(root / eb.samples_name(version, "wasm"), json.dumps(wasm_samples))
        (root / eb.tables_name("wasm")).write_text("run tables\n", encoding="utf-8")
        if with_portable:
            portable, portable_samples = runtime.summary_and_samples("native-portable", "native", (50.0, 10.0))
            (root / eb.summary_name(version, "native-portable")).write_text(json.dumps(portable), encoding="utf-8")
            eb.write_gzip(root / eb.samples_name(version, "native-portable"), json.dumps(portable_samples))

    def tables(self, with_portable: bool) -> str:
        import tempfile
        from pathlib import Path
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.publish_files(root, "0.12.0", with_portable)
            with patch.object(eb, "SUMMARY_DIR", root):
                return eb.page_tables("wasm")

    def test_a_runtime_page_shows_its_ratio_to_native_portable(self) -> None:
        text = self.tables(True)
        self.assertTrue(text.startswith("run tables"))
        self.assertIn("Ratio of `wasm` to `native-portable`", text)

    def test_without_the_portable_files_the_page_says_so(self) -> None:
        text = self.tables(False)
        self.assertIn("not shown", text)
        self.assertNotIn("Ratio of `wasm`", text)

    def test_a_native_configuration_page_is_its_run_tables_only(self) -> None:
        import json
        import tempfile
        from pathlib import Path
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            summary, _ = RuntimeTests().summary_and_samples("native", "native", (30.0, 9.0))
            (root / eb.summary_name("0.12.0", "native")).write_text(json.dumps(summary), encoding="utf-8")
            (root / eb.tables_name("native")).write_text("native tables\n", encoding="utf-8")
            with patch.object(eb, "SUMMARY_DIR", root):
                self.assertEqual(eb.page_tables("native"), "native tables\n")

    def test_published_summaries_pick_the_configuration_by_the_name_suffix(self) -> None:
        import tempfile
        from pathlib import Path
        from unittest.mock import patch

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("summary-0.12.0-native.json", "summary-0.12.0-native-portable.json", "summary-0.11.0.json"):
                (root / name).write_text("{}", encoding="utf-8")
            with patch.object(eb, "SUMMARY_DIR", root):
                self.assertEqual(sorted(eb.published_summaries("native")), ["0.12.0"])
                self.assertEqual(sorted(eb.published_summaries("native-portable")), ["0.12.0"])
                self.assertEqual(eb.published_summaries("wasm"), {})


class TableTests(unittest.TestCase):
    """The comparison table: a v1 summary beside v2 summaries, on two small fixtures."""

    @staticmethod
    def v1_case(case: str, reference: float, floating: float) -> dict[str, object]:
        ratio = floating / reference
        return {"case": case, "reference": {"median_ns": reference}, "floating": {"median_ns": floating}, "ratio": {"ratio": ratio, "ci_low": ratio, "ci_high": ratio}}

    @staticmethod
    def v2_case(case: str, reference: float, floating: float, status: str, low: float, high: float, raw_status: str = "met") -> dict[str, object]:
        ratio = floating / reference
        return {
            "case": case,
            "reference": {"net": {"net_ns": reference}},
            "floating": {"net": {"net_ns": floating}},
            "status": status,
            "raw_status": raw_status,
            "ratio_net": {"ratio": ratio, "ci_low": low, "ci_high": high},
            "ratio_raw": {"ratio": ratio * 1.5, "ci_low": ratio, "ci_high": ratio * 2.0},
        }

    def old(self) -> dict[str, object]:
        cases = [self.v1_case("decimal_gda/add/34", 20.0, 100.0), self.v1_case("binary/mul/256", 10.0, 40.0), self.v1_case("binary/add/53", 5.0, 40.0)]
        return {"schema": eb.SCHEMA_V1, "cases": cases}

    def new(self, configuration: str, bounds: tuple[float, float]) -> dict[str, object]:
        cases = [
            self.v2_case("binary/mul/256", 8.0, 24.0, stats.MET, 2.9, 3.0),  # the case order of a run is not the order of the table
            self.v2_case("decimal_gda/add/34", 19.0, 120.0, "tolerated", 5.5, 6.0),
            self.v2_case("binary/add/53", 4.0, 90.0, stats.UNRESOLVED, 1.0, 50.0, raw_status=stats.NOT_MET),
            self.v2_case("binary/sqrt/53", 4.0, 12.0, stats.NOT_MET, 2.9, 3.2),  # no old case
        ]
        protocol = {"floating_configuration": configuration, "target_ratio": bounds[0], "limit_ratio": bounds[1]}
        return {"schema": eb.SCHEMA, "protocol": protocol, "cases": cases}

    def test_rows_are_sorted_by_package_then_precision_and_carry_the_quotient(self) -> None:
        section = eb.table_section(self.old(), self.new("native", (3.0, 3.0)))
        self.assertEqual([row.case for row in section.rows], ["binary/add/53", "binary/sqrt/53", "binary/mul/256", "decimal_gda/add/34"])
        add, sqrt, mul, decimal = section.rows
        self.assertEqual((mul.old_ratio, mul.old_basis, mul.new_ratio, mul.new_basis), (4.0, "raw", 3.0, "net"))
        self.assertAlmostEqual(mul.quotient or 0.0, 0.75)
        self.assertIsNone(sqrt.old_ratio)
        self.assertIsNone(sqrt.quotient)
        self.assertEqual((add.new_basis, add.verdict, add.new_ratio), ("raw", "unresolved (raw not_met)", 90.0 / 4.0 * 1.5))  # the raw ratio of an unresolved case
        self.assertEqual((decimal.reference_ns, decimal.floating_ns), (19.0, 120.0))

    def test_counts_per_configuration_and_the_bounds_line(self) -> None:
        native = eb.table_section(self.old(), self.new("native", (3.0, 3.0)))
        wasm = eb.table_section(self.old(), self.new("wasm", (5.0, 10.0)))
        self.assertEqual({k: v for k, v in native.counts.items() if v}, {"met": 1, "tolerated": 1, "not_met": 1, "unresolved": 1})
        text = eb.render_table_markdown([native, wasm], "summary-0.11.0.json")
        self.assertIn("### Configuration `native` (target 3)", text)
        self.assertIn("### Configuration `wasm` (target 5, limit 10)", text)
        self.assertIn("1 met, 1 tolerated, 1 not met, 1 unresolved of 4 cases.", text)
        self.assertIn("not the same quantity", text)
        self.assertIn("the same quantity on both sides", text)
        self.assertIn("| `binary/mul/256` | 8 ns | 24 ns | 4.00 (raw) | 3.00 [2.90, 3.00] | met | 0.75 | 1.12 |", text)
        self.assertIn("(raw not_met)", text)
        self.assertIn("| n/a |", text)  # the case without an old ratio

    def test_a_v1_summary_in_the_new_position_has_no_verdict(self) -> None:
        section = eb.table_section(self.old(), self.old())
        self.assertIsNone(section.target)
        self.assertEqual({row.verdict for row in section.rows}, {stats.NOT_APPLICABLE})
        self.assertIn("3 cases, no verdict.", eb.render_table_markdown([section]))

    def test_the_csv_has_one_row_per_case_and_plain_numbers(self) -> None:
        import csv
        import io

        sections = [eb.table_section(self.old(), self.new("native", (3.0, 3.0))), eb.table_section(self.old(), self.new("wasm", (5.0, 10.0)))]
        rows = list(csv.DictReader(io.StringIO(eb.render_table_csv(sections))))
        self.assertEqual(len(rows), 8)
        self.assertEqual(tuple(rows[0]), eb.TABLE_COLUMNS)
        mul = next(r for r in rows if r["configuration"] == "wasm" and r["case"] == "binary/mul/256")
        self.assertEqual((mul["package"], mul["size"], mul["op"], mul["old_basis"], mul["new_basis"], mul["verdict"]), ("binary", "256", "mul", "raw", "net", "met"))
        self.assertEqual((float(mul["old_ratio"]), float(mul["new_ratio"]), float(mul["quotient"])), (4.0, 3.0, 0.75))
        sqrt = next(r for r in rows if r["case"] == "binary/sqrt/53")
        self.assertEqual((sqrt["old_ratio"], sqrt["old_basis"], sqrt["quotient"]), ("", "", ""))
        self.assertEqual((float(mul["new_raw_ratio"]), float(mul["old_raw_ratio"]), float(mul["quotient_raw"])), (4.5, 4.0, 1.125))  # 1.5 times the net ratio 3, over the v1 ratio 4
        self.assertEqual((sqrt["old_raw_ratio"], sqrt["quotient_raw"]), ("", ""))
        self.assertNotEqual(sqrt["new_raw_ratio"], "")

    def test_the_raw_quotient_compares_medians_on_both_sides(self) -> None:
        section = eb.table_section(self.old(), self.new("native", (3.0, 3.0)))
        add, sqrt, mul, decimal = section.rows
        self.assertAlmostEqual(mul.quotient_raw or 0.0, 4.5 / 4.0)  # new raw = 1.5 x the net ratio of the fixture
        self.assertAlmostEqual(decimal.quotient_raw or 0.0, (120.0 / 19.0 * 1.5) / 5.0)
        self.assertAlmostEqual(add.quotient_raw or 0.0, (90.0 / 4.0 * 1.5) / 8.0)  # an unresolved case has its raw quotient as well
        self.assertIsNone(sqrt.quotient_raw)  # no old case
        v2_old = self.new("native", (3.0, 3.0))
        again = eb.table_section(v2_old, v2_old)
        self.assertEqual({row.quotient_raw for row in again.rows}, {1.0})  # a v2 summary against itself: raw over raw
        v1 = eb.table_section(self.old(), self.old())
        self.assertEqual({row.quotient_raw for row in v1.rows}, {1.0})

    def test_a_v2_summary_without_a_limit_reads_the_limit_as_the_target(self) -> None:
        new = self.new("native", (3.0, 3.0))
        del new["protocol"]["limit_ratio"]  # type: ignore[index]
        section = eb.table_section(self.old(), new)
        self.assertEqual((section.target, section.limit), (3.0, 3.0))

    def test_the_command_writes_markdown_and_csv(self) -> None:
        import json
        import tempfile

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "old.json").write_text(json.dumps(self.old()), encoding="utf-8")
            (root / "native.json").write_text(json.dumps(self.new("native", (3.0, 3.0))), encoding="utf-8")
            (root / "wasm.json").write_text(json.dumps(self.new("wasm", (5.0, 10.0))), encoding="utf-8")
            arguments = ["table", str(root / "old.json"), str(root / "native.json"), str(root / "wasm.json"), "--markdown", str(root / "t.md"), "--csv", str(root / "t.csv")]
            self.assertEqual(eb.main(arguments), 0)
            text = (root / "t.md").read_text(encoding="utf-8")
            self.assertIn("Configuration `wasm`", text)
            self.assertIn("> native: The native compile settings", text)
            self.assertNotIn("> wasm: The native compile settings", text)
            self.assertEqual(len((root / "t.csv").read_text(encoding="utf-8").splitlines()), 9)


class ValidationTests(unittest.TestCase):
    """Oracle: level A (the output lines and the expected verdicts are written out here)."""

    def test_a_run_without_a_reference_is_never_validated(self) -> None:
        log = "EXTBENCH_CASE=binary/add/53 round=0 passed=3 failed=0 validated=no operands=8 distinct=8\nEXTBENCH_NOT_VALIDATED=binary/add/53\n"
        self.assertEqual(eb.floating_validation_status(log), (eb.NOT_VALIDATED, "binary/add/53"))

    def test_zero_failures_only_with_the_line_of_a_validated_run(self) -> None:
        self.assertEqual(eb.floating_validation_status("EXTBENCH_FAILED=0\n"), (eb.VALIDATED, "0"))
        self.assertEqual(eb.floating_validation_status("EXTBENCH_FAILED=3\n"), (eb.VALIDATION_FAILED, "3"))
        # a log that lost the line (a crash, a truncated read) says nothing: not "validated"
        self.assertEqual(eb.floating_validation_status("MAREMARK_JSONL={}\n")[0], eb.VALIDATION_UNKNOWN)
        self.assertEqual(eb.floating_validation_status("")[0], eb.VALIDATION_UNKNOWN)
        # not validated wins over a failure count printed by an older runner
        self.assertEqual(eb.floating_validation_status("EXTBENCH_FAILED=0\nEXTBENCH_NOT_VALIDATED=x\n")[0], eb.NOT_VALIDATED)

    def test_distinct_operands_are_counted_per_case(self) -> None:
        rows = [
            eb.Row("binary", "add", 53, 0, "0x1p0", "0x1p1"),
            eb.Row("binary", "add", 53, 1, "0x1p0", "0x1p1"),  # a repeat of row 0
            eb.Row("binary", "add", 53, 2, "0x1p0", "0x3p0"),
            eb.Row("binary", "sqrt", 53, 0, "0x5p0", None),
        ]
        self.assertEqual(eb.distinct_operand_counts(rows), {"binary/add/53": 2, "binary/sqrt/53": 1})

    def test_the_document_takes_the_worst_state_of_the_rounds(self) -> None:
        collected = eb.Collected()
        collected.validation_status = {0: (eb.VALIDATED, "0"), 1: (eb.VALIDATION_FAILED, "2")}
        collected.distinct_operands = {"binary/add/53": 8}
        document = eb.validation_document(collected)
        self.assertEqual(document["status"], eb.VALIDATION_FAILED)
        self.assertEqual(document["distinct_operands_per_case"], {"binary/add/53": 8})
        self.assertEqual(eb.validation_document(eb.Collected())["status"], eb.VALIDATION_UNKNOWN)

    def test_the_page_states_what_was_and_was_not_validated(self) -> None:
        ok = " ".join(eb.validation_paragraph({"status": eb.VALIDATED, "distinct_operands_per_case": {"a/b/1": 8, "a/c/2": 5}}))
        self.assertIn("canonical text", ok)
        self.assertIn("5 to 8 distinct operand sets", ok)
        self.assertIn("separate probe", ok)
        self.assertIn("null loop", ok)
        self.assertNotIn("every result", ok)
        no = " ".join(eb.validation_paragraph({"status": eb.NOT_VALIDATED, "detail": "binary/add/53"}))
        self.assertIn("NOT VALIDATED", no)
        self.assertNotIn("canonical text", no)
        failed = " ".join(eb.validation_paragraph({"status": eb.VALIDATION_FAILED, "detail": "4"}))
        self.assertIn("VALIDATION FAILED", failed)
        self.assertIn("One round reported 4", failed)


class KindTests(unittest.TestCase):
    """The five kinds: which package is measured against which library, and the cases of each."""

    def test_the_table_of_kinds_names_the_reference_of_each(self) -> None:
        self.assertEqual(
            {name: (k.reference_tool, k.unit) for name, k in eb.KINDS.items()},
            {
                "binary": ("mpfr", "bits"),
                "decimal_gda": ("libmpdec", "digits"),
                "interval": ("mpfi", "bits"),
                "decimal": ("libmpdec", "digits"),
                "decimal_gda_decnumber": ("decnumber", "digits"),
            },
        )
        self.assertEqual(eb.REFERENCE_TOOL["interval"], "mpfi")
        self.assertEqual(eb.BASE_KINDS, ("binary", "decimal_gda"))

    def test_every_kind_has_its_matrix_of_cases(self) -> None:
        cases = eb.benchmark_cases()
        per_kind = {kind: sum(1 for c in cases if c.kind == kind) for kind in eb.KIND_ORDER}
        # 7 operations by 5 bit sizes; 6 operations by 4 digit sizes
        self.assertEqual(per_kind, {"binary": 35, "decimal_gda": 24, "interval": 35, "decimal": 24, "decimal_gda_decnumber": 24})
        self.assertEqual(len(cases), 142)
        self.assertIn("sin", {c.op for c in cases if c.kind == "interval"})
        self.assertNotIn("sin", {c.op for c in cases if c.kind in ("decimal", "decimal_gda_decnumber")})
        self.assertEqual(len(eb.benchmark_cases(kinds=eb.BASE_KINDS)), 59)
        self.assertEqual([c.kind for c in eb.benchmark_cases([53], [16], ["add"], ["decimal", "binary"])], ["binary", "decimal"])

    def test_the_default_kinds_need_the_decnumber_sources_for_that_kind(self) -> None:
        self.assertNotIn("decimal_gda_decnumber", eb.default_kinds(False))
        self.assertEqual(eb.default_kinds(True), eb.KIND_ORDER)

    def test_kinds_that_share_a_stream_read_the_same_operands(self) -> None:
        rows = eb.generate_rows(5, 3, eb.benchmark_cases([53], [34], ["add"], ["binary", "interval", "decimal_gda", "decimal", "decimal_gda_decnumber"]))
        by_kind = {kind: [(r.a, r.b) for r in rows if r.kind == kind] for kind in eb.KIND_ORDER}
        self.assertEqual(by_kind["binary"], by_kind["interval"])
        self.assertEqual(by_kind["decimal_gda"], by_kind["decimal"])
        self.assertEqual(by_kind["decimal_gda"], by_kind["decimal_gda_decnumber"])
        self.assertNotEqual(by_kind["binary"][0][0], by_kind["decimal_gda"][0][0])

    def test_the_operands_of_the_existing_kinds_did_not_change(self) -> None:
        # The stream of a kind that has its own is named by the case id, as before the kinds were added.
        self.assertEqual(eb.Case("binary", "add", 53).stream_id, "binary/add/53")
        self.assertEqual(eb.Case("decimal_gda", "ln", 16).stream_id, "decimal_gda/ln/16")
        self.assertEqual(eb.Case("decimal", "ln", 16).stream_id, "decimal_gda/ln/16")

    def test_cases_sort_by_kind_then_operation_then_size(self) -> None:
        ids = ["decimal/add/16", "interval/sin/53", "binary/ln/53", "decimal_gda/add/16", "interval/add/128", "interval/add/53"]
        self.assertEqual(
            sorted(ids, key=eb._case_sort_key),
            ["binary/ln/53", "decimal_gda/add/16", "interval/add/53", "interval/add/128", "interval/sin/53", "decimal/add/16"],
        )

    def test_selected_cases_refuse_the_decnumber_kind_without_its_sources(self) -> None:
        args = eb.build_parser().parse_args(["gen", "--kinds", "decimal_gda_decnumber"])
        args.decnumber_src = None
        with self.assertRaises(ValueError):
            eb.selected_cases(args)
        args.kinds = None
        self.assertEqual(len(eb.selected_cases(args)), 118)  # every kind but the decNumber one
        args.decnumber_src = Path("/somewhere")
        self.assertEqual(len(eb.selected_cases(args)), 142)

    def test_the_tables_name_each_kind_by_its_library(self) -> None:
        results = [
            eb.CaseResult(  # only the fields the tables read
                case="interval/add/53", kind="interval", op="add", size=53, reference_tool="mpfi",
                reference=_side(10.0), floating=_side(20.0), ratio_raw=eb.RatioStats(2.0, 1.9, 2.1),
                ratio_net=eb.RatioStats(2.0, 1.9, 2.1), status=stats.MET, raw_status=stats.MET, borderline=False,
                reason="", drift=False, order=False, warm=False, noisy=False,
            )
        ]  # fmt: skip
        text = eb.render_markdown(results)
        self.assertIn("Interval: floating `interval` against MPFI", text)
        self.assertIn("Net ratio floating / MPFI", text)
        self.assertIn("| add | 2.00 [1.90, 2.10] met |", text)

    def test_unsupported_cases_are_listed_with_their_note(self) -> None:
        text = eb.render_markdown([], None, None, {"decimal/ln/1000": "not computed", "decimal/exp/1000": "not computed"})
        self.assertIn("Unsupported cases, not timed on either side", text)
        self.assertIn("`decimal/exp/1000` (not computed), `decimal/ln/1000` (not computed)", text)
        self.assertNotIn("Unsupported", eb.render_markdown([], None, None, {}))


def _side(ns: float) -> eb.SideResult:
    cell = eb.CellStats(ns, ns, ns, 1.0, 0.0, 1, 10, 100)
    return eb.SideResult(raw=cell, null=cell, net=eb.NetStats(ns, ns, ns, 10, 0.0, 0.0, 0.0))


class ProbeTests(unittest.TestCase):
    def test_probe_lines_are_read_per_case(self) -> None:
        log = (
            "noise\n"
            "EXTBENCH_PROBE=binary/add/53|ok|\n"
            "EXTBENCH_PROBE=decimal/ln/1000|unsupported|not computed|with a bar\n"
            "EXTBENCH_PROBE=interval/sin/53|mismatch|2 of 8 operands\n"
        )
        self.assertEqual(
            eb.parse_probe(log),
            {
                "binary/add/53": (eb.PROBE_OK, ""),
                "decimal/ln/1000": (eb.PROBE_UNSUPPORTED, "not computed|with a bar"),
                "interval/sin/53": (eb.PROBE_MISMATCH, "2 of 8 operands"),
            },
        )

    def test_a_malformed_probe_line_is_an_error_not_a_skipped_case(self) -> None:
        for line in ("EXTBENCH_PROBE=binary/add/53", "EXTBENCH_PROBE=binary/add/53|fine|", "EXTBENCH_PROBE="):
            with self.assertRaises(ValueError):
                eb.parse_probe(line)


class FakeHarnessTests(unittest.TestCase):
    """`prepare_run` and `command_probe` with a fake C harness and a canned probe log of the floating side: what is
    timed and what is reported does not depend on the real libraries."""

    CASES = ("binary/add/53", "interval/add/53", "decimal/add/16")
    CHECKS = ("binary_check/add/53", "decimal_check/add/16", "decimal_check/mul/16", "decimal_check/div/16")
    CHECK_OK = "".join(f"EXTBENCH_PROBE={case}|ok|\n" for case in CHECKS)

    def run_prepare(self, probe_log: str, command: object = None) -> tuple[eb.PreparedRun | None, int | None]:
        import argparse
        import subprocess
        import tempfile
        from unittest import mock

        args = argparse.Namespace(
            decnumber_src=None, prefix=Path("/nowhere"), cc="cc", cflags="-O2", seed=1, input_seed=5,
            binary_precisions=[53], decimal_digits=[16], ops=["add"], kinds=["binary", "interval", "decimal"],
            moon_env=[], target="native", out=None, skip_if_missing=False,
        )  # fmt: skip
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            args.out = out
            finished = subprocess.CompletedProcess([], 0, stdout="")
            with (
                mock.patch.object(eb, "build_harness", return_value=out / "extbench"),
                mock.patch.object(eb, "capture", return_value="{}"),
                mock.patch.object(eb.subprocess, "run", return_value=finished),
                mock.patch.object(eb, "run_floating", return_value=probe_log),
            ):
                if command is None:
                    return eb.prepare_run(args, out, eb.PRESETS["quick"], {}, "native"), None
                return None, eb.command_probe(args)

    LOG_ALL = (
        "EXTBENCH_PROBE=binary/add/53|ok|\n"
        "EXTBENCH_PROBE=interval/add/53|unsupported|the library refuses it\n"
        "EXTBENCH_PROBE=decimal/add/16|mismatch|3 of 8 operands\n"
    ) + CHECK_OK

    def test_an_unsupported_and_a_mismatched_case_are_not_timed(self) -> None:
        prepared, _ = self.run_prepare(self.LOG_ALL)
        assert prepared is not None
        self.assertEqual(prepared.case_ids, ["binary/add/53"])
        self.assertEqual(prepared.unsupported, {"interval/add/53": "the library refuses it"})
        self.assertEqual(prepared.mismatched, {"decimal/add/16": "3 of 8 operands"})
        self.assertEqual([c.id for c in prepared.cases], list(self.CASES))  # the inputs and the reference still cover all of them

    def test_a_case_the_probe_did_not_report_is_an_error(self) -> None:
        log = "EXTBENCH_PROBE=binary/add/53|ok|\nEXTBENCH_PROBE=decimal/add/16|ok|\n" + self.CHECK_OK
        with self.assertRaisesRegex(RuntimeError, "interval/add/53"):
            self.run_prepare(log)
        without_checks = "".join(f"EXTBENCH_PROBE={case}|ok|\n" for case in self.CASES)
        with self.assertRaisesRegex(RuntimeError, "binary_check/add/53"):
            self.run_prepare(without_checks)

    def test_probe_exits_1_on_a_mismatch_and_0_otherwise(self) -> None:
        self.assertEqual(self.run_prepare(self.LOG_ALL, command=True)[1], 1)
        unsupported_only = self.LOG_ALL.replace("mismatch|3 of 8 operands", "ok|")
        self.assertEqual(self.run_prepare(unsupported_only, command=True)[1], 0)
        everything_ok = "".join(f"EXTBENCH_PROBE={case}|ok|\n" for case in (*self.CASES, *self.CHECKS))
        self.assertEqual(self.run_prepare(everything_ok, command=True)[1], 0)
        failed_check = everything_ok.replace("decimal_check/mul/16|ok|", "decimal_check/mul/16|mismatch|1 of 4 operands")
        self.assertEqual(self.run_prepare(failed_check, command=True)[1], 1)

    def test_a_failed_check_case_is_not_timed_and_names_the_case(self) -> None:
        import argparse
        from unittest import mock

        failed = self.CHECK_OK.replace("decimal_check/mul/16|ok|", "decimal_check/mul/16|mismatch|1 of 4 operands")
        prepared, _ = self.run_prepare("".join(f"EXTBENCH_PROBE={case}|ok|\n" for case in self.CASES) + failed)
        assert prepared is not None
        self.assertEqual(prepared.check_failures, {"decimal_check/mul/16": "mismatch: 1 of 4 operands"})
        self.assertEqual(prepared.case_ids, list(self.CASES))  # the checks are never in the timed list
        args = argparse.Namespace(
            preset="quick", target="native", configuration=None, moon_env=[], rounds=1, warmup_us=None, out=Path("/nonexistent-out"), resume=True,
        )  # fmt: skip
        with mock.patch.object(eb, "prepare_run", return_value=prepared), mock.patch.object(Path, "mkdir"):
            with self.assertRaisesRegex(RuntimeError, "decimal_check/mul/16"):
                eb.command_run(args)

    def test_the_meta_of_a_run_carries_what_was_not_timed(self) -> None:
        import argparse

        prepared, _ = self.run_prepare(self.LOG_ALL)
        assert prepared is not None
        args = argparse.Namespace(input_seed=5, seed=7, preset="standard", cflags="-O2")
        meta = eb.run_meta(prepared, args, "native", {"K": "V"}, "native", "i" * 8, "r" * 8, {})
        self.assertEqual(meta["unsupported_cases"], {"interval/add/53": "the library refuses it"})
        self.assertEqual(meta["mismatched_cases"], {"decimal/add/16": "3 of 8 operands"})
        self.assertEqual(meta["kinds"], ["binary", "interval", "decimal"])
        self.assertEqual((meta["input_seed"], meta["order_seed"], meta["preset"]), (5, 7, "standard"))
        self.assertEqual((meta["inputs_sha256"], meta["reference_sha256"], meta["floating_environment"]), ("i" * 8, "r" * 8, {"K": "V"}))
        self.assertEqual((meta["floating_configuration"], meta["target"], meta["c_flags"], meta["operands_per_case"]), ("native", "native", "-O2", 8))

    def test_results_and_report_list_what_was_not_timed(self) -> None:
        import json
        import tempfile

        collected = eb.Collected()
        ReductionTests.fill(collected, "binary/add/53", floating=(20.0, 10.0), reference=(5.0, 1.0))
        meta: dict[str, object] = {
            "unsupported_cases": {"decimal/ln/1000": "not computed"},
            "mismatched_cases": {"interval/add/53": "3 of 8 operands"},
            "target": "native", "floating_configuration": "native",
        }  # fmt: skip
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            eb.finish(collected, ReductionTests.PROTOCOL, 1, meta, out)
            document = json.loads((out / "results.json").read_text(encoding="utf-8"))
            report = (out / "results.md").read_text(encoding="utf-8")
        self.assertEqual(document["unsupported_cases"], {"decimal/ln/1000": "not computed"})
        self.assertEqual(document["mismatched_cases"], {"interval/add/53": "3 of 8 operands"})
        self.assertEqual([c["case"] for c in document["cases"]], ["binary/add/53"])  # no ratio for either
        self.assertIn("Unsupported cases, not timed on either side", report)
        self.assertIn("`decimal/ln/1000` (not computed)", report)
        self.assertIn("Cases whose results differ from the reference, not timed and with no ratio", report)
        self.assertIn("`interval/add/53` (3 of 8 operands)", report)
        self.assertEqual(document["protocol"]["floating_configuration"], "native")


class CheckRowTests(unittest.TestCase):
    """The check rows are ties and range limits by construction: the tests redo the arithmetic with integers and
    fractions, not with a decimal library."""

    @staticmethod
    def value(text: str) -> "Fraction":
        from fractions import Fraction

        coefficient, exponent = text.split("E")
        return Fraction(int(coefficient)) * Fraction(10) ** int(exponent)

    @staticmethod
    def digits(value: "Fraction") -> tuple[int, int]:
        """`(coefficient, exponent)` of a decimal fraction with the fewest digits: no trailing zeros."""
        exponent = 0
        while value.denominator != 1:
            value *= 10
            exponent -= 1
        coefficient = int(value)
        while coefficient % 10 == 0 and coefficient != 0:
            coefficient //= 10
            exponent += 1
        return coefficient, exponent

    def test_decimal_add_mul_and_div_rows_are_exact_ties(self) -> None:
        for kind in ("decimal", "decimal_gda", "decimal_gda_decnumber"):
            for size in (16, 34, 100, 1000):
                rows = {(r.op, r.index): r for r in eb.check_rows(kind, size)}
                for op in ("add", "mul", "div"):
                    for index in (0, 1):
                        row = rows[(op, index)]
                        a, b = self.value(row.a), self.value(row.b or "")
                        exact = {"add": a + b, "mul": a * b, "div": a / b}[op]
                        coefficient, _ = self.digits(exact)
                        self.assertEqual(len(str(coefficient)), size + 1, (kind, size, op, index))
                        self.assertEqual(coefficient % 10, 5)  # the dropped digit is exactly 5 and nothing follows
                        # one row has an even digit before it, the other an odd digit: half even, half up and half down differ
                        self.assertEqual((coefficient // 10) % 2, index, (kind, size, op, index))

    def test_binary_add_rows_are_exact_ties(self) -> None:
        for size in (53, 128, 8192):
            rows = eb.check_rows("binary", size)
            self.assertEqual([(r.op, r.index) for r in rows], [("add", 0), ("add", 1)])
            for index, row in enumerate(rows):
                from fractions import Fraction

                def read(text: str) -> Fraction:
                    mantissa, exponent = text[2:].split("p")
                    return Fraction(int(mantissa, 16)) * Fraction(2) ** int(exponent)

                total = read(row.a) + read(row.b or "")
                scaled = total * 2  # a tie at ulp 1: a multiple of 1/2 that is not an integer
                self.assertEqual(scaled.denominator, 1)
                self.assertEqual(int(scaled) % 2, 1)
                self.assertEqual(int(total) % 2, index)  # the integer below the tie is even for row 0 and odd for row 1
                self.assertEqual(int(total).bit_length(), size)

    def test_the_overflow_rows_sit_on_the_largest_exponent_of_the_context(self) -> None:
        for kind, size, top in (("decimal", 16, 999999), ("decimal", 1000, 1000000), ("decimal_gda", 1000, 999999), ("decimal_gda_decnumber", 34, 999999)):
            self.assertEqual(eb.decimal_emax(kind, size), top)
            rows = {r.index: r for r in eb.check_rows(kind, size) if r.op == "mul"}

            def product(row: eb.Row) -> tuple[int, int]:  # coefficient and exponent, never the number itself (a million digits)
                (ca, ea), (cb, eb_) = (tuple(int(part) for part in text.split("E")) for text in (row.a, row.b or ""))
                return ca * cb, ea + eb_

            def adjusted(coefficient: int, exponent: int) -> int:
                return exponent + len(str(coefficient)) - 1

            for index in (2, 3, 4):  # the operands are readable in the context: no exponent above `e_max - p + 1`
                for text in (rows[index].a, rows[index].b or ""):
                    coefficient, exponent = (int(part) for part in text.split("E"))
                    self.assertLessEqual(len(str(coefficient)), size)
                    self.assertLessEqual(exponent, top - size + 1)
            self.assertEqual(adjusted(*product(rows[2])), top)  # adjusted exponent is exactly the largest one
            self.assertEqual(adjusted(*product(rows[3])), top + 1)  # one beyond: overflow
            coefficient, exponent = product(rows[4])
            self.assertEqual((coefficient, exponent), (1, top - size + 2))  # one digit, one above the largest exponent of p digits

    def test_check_cases_exist_for_the_kinds_and_sizes_of_the_cases_only(self) -> None:
        cases = eb.benchmark_cases([53, 128], [16], ["add"], ["binary", "interval", "decimal"])
        ids = eb.check_case_ids(eb.check_rows_for(cases))
        self.assertEqual(ids, ["binary_check/add/53", "binary_check/add/128", "decimal_check/add/16", "decimal_check/mul/16", "decimal_check/div/16"])
        self.assertEqual(eb.check_rows("interval", 53), [])
        self.assertTrue(all(r.kind.endswith(eb.CHECK_SUFFIX) for r in eb.check_rows_for(cases)))

    def test_the_operand_file_carries_the_check_rows_after_the_cases(self) -> None:
        import argparse
        import tempfile

        args = argparse.Namespace(
            input_seed=5, binary_precisions=[53], decimal_digits=[16], ops=["add"], kinds=["binary", "decimal"], decnumber_src=None,
        )  # fmt: skip
        with tempfile.TemporaryDirectory() as directory:
            inputs, cases = eb.prepare_inputs(args, Path(directory))
            lines = inputs.read_text(encoding="utf-8").splitlines()[1:]
        kinds = [line.split(" ")[0] for line in lines]
        self.assertEqual(kinds[: 2 * eb.OPERANDS_PER_CASE], ["binary"] * eb.OPERANDS_PER_CASE + ["decimal"] * eb.OPERANDS_PER_CASE)
        self.assertTrue(all(k.endswith("_check") for k in kinds[2 * eb.OPERANDS_PER_CASE :]))
        self.assertEqual([c.id for c in cases], ["binary/add/53", "decimal/add/16"])  # the checks are not cases to time


class FloatingEnvironmentTests(unittest.TestCase):
    def test_the_files_of_a_run_are_given_to_moon_by_absolute_path(self) -> None:
        import subprocess
        from unittest import mock

        finished = subprocess.CompletedProcess([], 0, stdout="")
        with mock.patch.object(eb.subprocess, "run", return_value=finished) as run:
            eb.run_floating(Path("rel/inputs.txt"), Path("rel/reference.txt"), ["binary/add/53"], eb.PRESETS["quick"], 1, 0, probe=True)
        env = run.call_args.kwargs["env"]
        self.assertTrue(Path(env["EXTBENCH_INPUTS"]).is_absolute())
        self.assertTrue(Path(env["EXTBENCH_REFERENCE"]).is_absolute())
        self.assertEqual(env["EXTBENCH_PROBE"], "1")
        self.assertEqual(env["EXTBENCH_CASES"], "binary/add/53")


class SkipTests(unittest.TestCase):
    def test_missing_headers_name_what_the_prefix_lacks(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as directory:
            prefix = Path(directory)
            self.assertEqual(eb.missing_headers(prefix), ["gmp.h", "mpfr.h", "mpfi.h", "mpdecimal.h"])
            (prefix / "include").mkdir()
            for name in ("gmp.h", "mpfr.h", "mpdecimal.h"):
                (prefix / "include" / name).write_text("")
            self.assertEqual(eb.missing_headers(prefix), ["mpfi.h"])

    def test_probe_skips_without_the_libraries_when_asked(self) -> None:
        import argparse
        import tempfile

        with tempfile.TemporaryDirectory() as directory:
            args = argparse.Namespace(prefix=Path(directory), skip_if_missing=True)
            self.assertEqual(eb.command_probe(args), 0)  # nothing is built or run: no other attribute is read


class DecNumberPinTests(unittest.TestCase):
    def test_only_the_pinned_files_are_accepted(self) -> None:
        pinned = dict(eb.DECNUMBER_FILES)
        self.assertEqual(eb.decnumber_pin_problems(pinned), [])
        self.assertEqual(eb.DECNUMBER_VERSION, "3.68")
        changed = {**pinned, "decNumber.c": "0" * 64}
        self.assertEqual(len(eb.decnumber_pin_problems(changed)), 1)
        self.assertIn("decNumber.c", eb.decnumber_pin_problems(changed)[0])
        self.assertIn("decContext.c", eb.decnumber_pin_problems({"decNumber.c": pinned["decNumber.c"]})[0])
        self.assertEqual(len(eb.decnumber_pin_problems({})), len(eb.DECNUMBER_FILES))
        # the headers are pinned as well: another DECDPUN is another decNumber.h
        self.assertEqual({"decNumber.h", "decNumberLocal.h", "decContext.h", "decDPD.h"} - set(eb.DECNUMBER_FILES), set())
        self.assertIn("decNumber.h", eb.decnumber_pin_problems({**pinned, "decNumber.h": "1" * 64})[0])

    def test_a_directory_that_is_not_the_pin_is_refused_before_building(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "decNumber.c").write_text("not the file")
            with self.assertRaises(RuntimeError):
                eb.decnumber_sources(Path(directory))

    def test_the_pin_matches_the_probe_header(self) -> None:
        text = (Path(__file__).resolve().parent / "decnumber_probe.c").read_text(encoding="utf-8")
        self.assertIn("decNumber 3.68", text)
        self.assertIn("14ec2cf30b58758493a7661b78b80abfb281652b61a425b85cda83173518fe25", text)


if __name__ == "__main__":
    unittest.main()
