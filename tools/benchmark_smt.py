"""Run one matched benchmark pair on a Windows host with a Hyper-V vCPU.

The guest must already pin both builds to the selected vCPU. This opt-in
host guard pins that vCPU's thread and checks its physical sibling. It never
changes other processes' affinity or the system's SMT settings.
"""

from __future__ import annotations

import argparse
import ctypes as ct
import json
import os
import struct
import subprocess
import sys
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager, ExitStack
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import TypeVar

T = TypeVar("T")


@dataclass(frozen=True)
class Reading:
    worker_cycles: int
    worker_run: int
    sibling_run: int
    sibling_clock: int
    sibling_switches: int
    sibling_user: int
    sibling_utility: int
    utility_clock: int


def sibling_of(topology: dict[int, int], cpu: int) -> int:
    """Map logical processors to physical cores without assuming adjacent IDs."""
    if not 0 <= cpu < 64 or cpu not in topology:
        raise ValueError(f"logical processor {cpu} is unavailable")
    peers = [i for i, core in topology.items() if i != cpu and core == topology[cpu]]
    if len(peers) != 1:
        raise ValueError(f"expected one SMT sibling for processor {cpu}, found {peers}")
    return peers[0]


def rejection(start: Reading, end: Reading) -> str:
    if end.worker_cycles <= start.worker_cycles or end.worker_run <= start.worker_run:
        return "worker inactive"
    if start.sibling_run != end.sibling_run or start.sibling_clock != end.sibling_clock:
        return "sibling ran"
    if start.sibling_switches != end.sibling_switches or start.sibling_user != end.sibling_user:
        return "sibling switched or ran user code"
    # Hyper-V can defer updates on a sleeping CPU. Independently require
    # zero work on the Windows utility counter with a live sample base.
    if start.sibling_utility != end.sibling_utility or end.utility_clock <= start.utility_clock:
        return "sibling utility changed or unavailable"
    return ""


def idle_witness(end: Reading, later: Reading, elapsed_ns: int, since_end_ns: int) -> bool:
    # A parked logical processor can keep its last accounting timestamp until
    # it wakes up. Check the first later update to distinguish idle from stale.
    span = later.sibling_clock - end.sibling_clock
    run = later.sibling_run - end.sibling_run
    return (
        0 <= run < span
        and run * 100 <= since_end_ns
        and later.sibling_switches > end.sibling_switches
        and (span - run) * 100 >= elapsed_ns > 0
    )


@dataclass(frozen=True)
class Guard:
    cpu: int
    sibling: int
    read: Callable[[], Reading]

    def pair(
        self,
        measure: Callable[[], T],
        record: Callable[[dict], None],
        *,
        attempts: int = 1,
        witness_timeout: float = 0.5,
    ) -> T:
        """Retry the entire pair in the original order. Never filter on a timing."""
        if attempts < 1:
            raise ValueError("attempts must be positive")
        for attempt in range(1, attempts + 1):
            start = self.read()
            t0 = time.perf_counter_ns()
            value = measure()
            t1 = time.perf_counter_ns()
            elapsed = t1 - t0
            end = self.read()
            reason = rejection(start, end)
            witness = None
            since_end = 0
            if not reason:
                deadline = time.monotonic() + witness_timeout
                while time.monotonic() < deadline:
                    time.sleep(0.005)
                    witness = self.read()
                    if witness.sibling_clock != end.sibling_clock:
                        break
                since_end = time.perf_counter_ns() - t1
                if witness is None or not idle_witness(end, witness, elapsed, since_end):
                    reason = "idle interval unconfirmed"
            record({
                "cpu": self.cpu, "sibling": self.sibling, "attempt": attempt, "elapsed_ns": elapsed,
                "start": asdict(start), "end": asdict(end),
                "witness": asdict(witness) if witness else None, "since_end_ns": since_end,
                "accepted": not reason, "reason": reason,
            })
            if not reason:
                return value
        raise RuntimeError(f"no uncontended pair in {attempts} attempts")


def _api(lib, name, restype, *args):
    function = getattr(lib, name)
    function.argtypes = args
    function.restype = restype
    return function


def _check(value):
    if not value:
        raise ct.WinError(ct.get_last_error())
    return value


def _pdh(status: int) -> None:
    if status:
        raise OSError(f"Windows performance counter error 0x{status & 0xffffffff:08x}")


def _topology(kernel) -> dict[int, int]:
    ulong, ptr = ct.c_uint32, ct.c_void_p
    groups = _api(kernel, "GetActiveProcessorGroupCount", ct.c_ushort)()
    if groups != 1:
        raise RuntimeError("the Hyper-V counter mapping requires one processor group")
    query = _api(kernel, "GetSystemCpuSetInformation", ct.c_int, ptr, ulong, ptr, ptr, ulong)
    length = ulong()
    query(None, 0, ct.byref(length), None, 0)
    buf = ct.create_string_buffer(_check(length.value))
    _check(query(buf, len(buf), ct.byref(length), None, 0))
    result = {}
    offset = 0
    while offset < length.value:
        size, kind, _, group, index, core = struct.unpack_from("<IIIHBB", buf, offset)
        if size < 16 or offset + size > length.value:
            raise RuntimeError("invalid CPU set information")
        if kind == 0 and group == 0:
            result[index] = core
        offset += size
    return result


class _Raw(ct.Structure):
    # PDH_RAW_COUNTER: DWORD, FILETIME, two LARGE_INTEGERs and DWORD.
    _fields_ = [
        ("status", ct.c_uint32), ("timestamp", ct.c_uint32 * 2),
        ("first", ct.c_int64), ("second", ct.c_int64), ("multi", ct.c_uint32),
    ]


def _reader(stack: ExitStack, kernel, handle, cpu: int, peer: int):
    pdh = ct.WinDLL("pdh", use_last_error=True)
    ptr, number, text = ct.c_void_p, ct.c_int, ct.c_wchar_p
    query = ptr()
    _pdh(_api(pdh, "PdhOpenQueryW", number, text, ptr, ptr)(None, None, ct.byref(query)))
    stack.callback(_api(pdh, "PdhCloseQuery", number, ptr), query)
    add = _api(pdh, "PdhAddEnglishCounterW", number, ptr, text, ptr, ptr)
    collect = _api(pdh, "PdhCollectQueryData", number, ptr)
    raw = _api(pdh, "PdhGetRawCounterValue", number, ptr, ptr, ptr)
    cycles = _api(kernel, "QueryThreadCycleTime", number, ptr, ptr)

    def counter(path: str):
        h = ptr()
        _pdh(add(query, path, None, ct.byref(h)))
        return h

    hv = r"\Hyper-V Hypervisor Logical Processor(Hv LP {})"
    worker = counter(hv.format(cpu) + r"\% Total Run Time")
    sibling = counter(hv.format(peer) + r"\% Total Run Time")
    switches = counter(hv.format(peer) + r"\Context Switches/sec")
    user = counter(rf"\Processor Information(0,{peer})\% User Time")
    utility = counter(rf"\Processor Information(0,{peer})\% Processor Utility")

    def sample(h) -> _Raw:
        value = _Raw()
        _pdh(raw(h, None, ct.byref(value)))
        if value.status not in (0, 1):  # VALID_DATA or NEW_DATA
            _pdh(value.status)
        return value

    def read() -> Reading:
        _pdh(collect(query))
        ticks = ct.c_uint64()
        _check(cycles(handle, ct.byref(ticks)))
        other = sample(sibling)
        work = sample(utility)
        return Reading(ticks.value, sample(worker).first, other.first, other.second,
                       sample(switches).first, sample(user).first, work.first, work.second)

    return read


@contextmanager
def pin_vcpu(pid: int, thread_id: int, cpu: int) -> Iterator[Guard]:
    """Pin just the named thread for the duration of the measurement."""
    if not 0 < pid < 2**32 or not 0 < thread_id < 2**32:
        raise ValueError("invalid process or thread ID")
    if os.name != "nt" or ct.sizeof(ct.c_void_p) != 8:
        raise RuntimeError("the host guard requires 64-bit Windows and Hyper-V counters")
    kernel = ct.WinDLL("kernel32", use_last_error=True)
    peer = sibling_of(_topology(kernel), cpu)
    ptr, number, size = ct.c_void_p, ct.c_uint32, ct.c_size_t
    with ExitStack() as stack:
        open_thread = _api(kernel, "OpenThread", ptr, number, ct.c_int, number)
        handle = _check(open_thread(0x20 | 0x40, False, thread_id))  # SET_INFORMATION | QUERY_INFORMATION
        stack.callback(_api(kernel, "CloseHandle", ct.c_int, ptr), handle)
        if _check(_api(kernel, "GetProcessIdOfThread", number, ptr)(handle)) != pid:
            raise ValueError("the thread does not belong to the specified process")
        affinity = _api(kernel, "SetThreadAffinityMask", size, ptr, size)
        read = _reader(stack, kernel, handle, cpu, peer)
        old = _check(affinity(handle, 1 << cpu))
        try:
            if not old & (1 << cpu):
                raise ValueError("processor is outside the original thread affinity")
            yield Guard(cpu, peer, read)
        finally:
            _check(affinity(handle, old))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pid", type=int, required=True, help="VM process ID on this host")
    parser.add_argument("--thread", type=int, required=True, help="host thread ID for the selected vCPU")
    parser.add_argument("--cpu", type=int, required=True, help="host logical processor")
    parser.add_argument("--log", type=Path, required=True, help="new JSONL audit log")
    parser.add_argument("--attempts", type=int, default=1, help="maximum runs of the complete command")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="repeatable pair command, results on stdout")
    args = parser.parse_args()
    cmd = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not cmd or args.attempts < 1:
        parser.error("provide a pair command and a positive attempt limit")

    def measure() -> bytes:
        return subprocess.run(cmd, check=True, stdout=subprocess.PIPE).stdout

    with args.log.open("x", encoding="utf-8") as log:
        def record(row):
            print(json.dumps(row), file=log, flush=True)

        with pin_vcpu(args.pid, args.thread, args.cpu) as guard:
            output = guard.pair(measure, record, attempts=args.attempts)
    sys.stdout.buffer.write(output)
    return 0


if __name__ == "__main__":
    sys.exit(main())
