///|
fn env_text(name : String) -> String? {
  @env.get_env_var(name)
}

///|
fn env_int(name : String, default : Int32) -> Int32 {
  match env_text(name) {
    Some(text) => @string.parse_int(text) catch { _ => default }
    None => default
  }
}

///|
fn env_double(name : String, default : Double) -> Double {
  match env_text(name) {
    Some(text) => @string.parse_double(text) catch { _ => default }
    None => default
  }
}

///|
fn external_protocol_from_env() -> ExternalProtocol {
  let base = ExternalProtocol::default()
  {
    warmup_iterations: env_int(
      "EXTBENCH_WARMUP_ITERATIONS",
      base.warmup_iterations,
    ),
    warmup_time_us: env_double("EXTBENCH_WARMUP_US", base.warmup_time_us),
    target_batch_time_us: env_double(
      "EXTBENCH_TARGET_BATCH_US",
      base.target_batch_time_us,
    ),
    min_batch_iterations: env_int(
      "EXTBENCH_MIN_BATCH",
      base.min_batch_iterations,
    ),
    max_batch_iterations: env_int(
      "EXTBENCH_MAX_BATCH",
      base.max_batch_iterations,
    ),
    max_sample_time_us: env_double(
      "EXTBENCH_MAX_SAMPLE_US",
      base.max_sample_time_us,
    ),
    exploratory: env_int("EXTBENCH_EXPLORATORY", base.exploratory),
    confirmatory: env_int("EXTBENCH_CONFIRMATORY", base.confirmatory),
  }
}

///|
/// Reads the operand file and the MPFR/libmpdec reference file named by
/// `EXTBENCH_INPUTS` and `EXTBENCH_REFERENCE`, then times floating on every
/// case of `EXTBENCH_CASES` (comma separated `kind/op/size`, in that order;
/// all cases of the file when unset). Every implementation is validated
/// against the reference results before it is timed.
#skip("performance benchmark")
// oracle: A, S
// source: the reference file named by EXTBENCH_REFERENCE, written by tools/external_baseline.py with the C harness
//   tools/external_baseline.c (MPFR for binary, libmpdec for decimal_gda); every implementation is validated
//   against its canonical text, read by the parser of canonical.mbt and not by the library. Without a reference
//   file nothing is validated: the block says so (EXTBENCH_NOT_VALIDATED) and the verdict is level S. The block
//   is #skip (performance benchmark) and needs the environment variables
// shares: binary_spec and decimal_spec (build the timed implementations and their validation); the library reads the
//   operand file, the reference file is read by canonical_binary and canonical_decimal only
async test "external baseline floating" {
  let version = match env_text("EXTBENCH_VERSION") {
    Some(text) if !text.is_empty() => text
    _ => "unknown"
  }
  let inputs_path = match env_text("EXTBENCH_INPUTS") {
    Some(path) => path
    None => abort("EXTBENCH_INPUTS is not set; run `just bench external run`")
  }
  let inputs = parse_cases(@fs.read_file_to_string(inputs_path))
  let references = match env_text("EXTBENCH_REFERENCE") {
    Some(path) => parse_cases(@fs.read_file_to_string(path))
    None => Map([])
  }
  let case_ids : Array[String] = match env_text("EXTBENCH_CASES") {
    Some(list) => list.split(",").map(part => part.to_owned()).collect()
    None => inputs.keys().collect()
  }
  let protocol = external_protocol_from_env().run_protocol()
  let seed = env_int("EXTBENCH_SEED", 20261118).to_uint64()
  let round = env_int("EXTBENCH_ROUND", 0)
  let detected = @env_detect.detect(
    compiler_flags=env_text("EXTBENCH_MOON_FLAGS").unwrap_or("unknown"),
    dtype_abi="binary+decimal_gda+interval+decimal",
    concurrency=1,
  )
  // EXTBENCH_PROBE=1: no timing; one `EXTBENCH_PROBE=<case>|<state>|<note>` line per case (see `probe_case`).
  let probe = env_text("EXTBENCH_PROBE") is Some("1")
  let mut failures = 0
  let unvalidated : Array[String] = []
  for id in case_ids {
    guard parse_case_id(id) is Some((kind, op, size)) else {
      abort("malformed case " + id)
    }
    guard inputs.get(id) is Some(rows) else { abort("no input rows for " + id) }
    let reference_rows = references.get(id).unwrap_or([])
    if reference_rows.is_empty() {
      unvalidated.push(id)
    }
    if probe {
      let (state, note) = probe_case(kind, op, size, rows, reference_rows)
      println("EXTBENCH_PROBE=" + id + "|" + state + "|" + note)
      continue
    }
    let distinct : Map[String, Bool] = Map([])
    for row in rows {
      distinct[row.a + " " + row.b] = true
    }
    if kind.has_suffix("_check") {
      abort("a check case is probed, never timed: " + id)
    }
    let stream = @event.streaming_jsonl(
      line => println("MAREMARK_JSONL=" + line),
      "stdout://external/" + id + "/round-" + round.to_string(),
    )
    let summary = match kind {
      "binary" =>
        match binary_spec(op, size, rows, reference_rows, version~) {
          Some(spec) =>
            @benchkit.run(spec, detected.snapshot, stream, seed, protocol)
          None => abort("unknown binary operation " + op)
        }
      "decimal_gda" | "decimal_gda_decnumber" =>
        match decimal_spec(kind, op, size, rows, reference_rows, version~) {
          Some(spec) =>
            @benchkit.run(spec, detected.snapshot, stream, seed, protocol)
          None => abort("unknown decimal operation " + op)
        }
      "interval" =>
        match interval_spec(op, size, rows, reference_rows, version~) {
          Some(spec) =>
            @benchkit.run(spec, detected.snapshot, stream, seed, protocol)
          None => abort("unknown interval operation " + op)
        }
      "decimal" =>
        match core_decimal_spec(op, size, rows, reference_rows, version~) {
          Some(spec) =>
            @benchkit.run(spec, detected.snapshot, stream, seed, protocol)
          None => abort("unknown decimal operation " + op)
        }
      _ => abort("unknown kind " + kind)
    }
    failures += summary.failed_count
    println(
      "EXTBENCH_CASE=" +
      id +
      " round=" +
      round.to_string() +
      " passed=" +
      summary.passed_count.to_string() +
      " failed=" +
      summary.failed_count.to_string() +
      " validated=" +
      (if reference_rows.is_empty() { "no" } else { "yes" }) +
      " operands=" +
      rows.length().to_string() +
      " distinct=" +
      distinct.length().to_string(),
    )
  }
  if probe {
    return
  }
  if unvalidated.is_empty() {
    println("EXTBENCH_FAILED=" + failures.to_string())
  } else {
    // No `EXTBENCH_FAILED=0`: a count of failures against nothing is not a result.
    println("EXTBENCH_NOT_VALIDATED=" + unvalidated.join(","))
  }
}

///|
/// The measurement protocol, the same numbers the C harness receives.
struct ExternalProtocol {
  warmup_iterations : Int32
  warmup_time_us : Double
  target_batch_time_us : Double
  min_batch_iterations : Int32
  max_batch_iterations : Int32
  max_sample_time_us : Double
  exploratory : Int32
  confirmatory : Int32
}

///|
fn ExternalProtocol::default() -> ExternalProtocol {
  {
    warmup_iterations: 3,
    warmup_time_us: 5000.0,
    target_batch_time_us: 20000.0,
    min_batch_iterations: 1,
    max_batch_iterations: 1000000,
    max_sample_time_us: 500000.0,
    exploratory: 3,
    confirmatory: 20,
  }
}

///|
fn ExternalProtocol::run_protocol(
  self : ExternalProtocol,
) -> @runner.ValidatedProtocol {
  let protocol = @model.RunProtocol::new(
    @model.ExperimentDesign::FixedDatasetRepeatedMeasurements,
    self.warmup_iterations,
    Some(self.warmup_time_us),
    @model.CalibrationProtocol::new(
      self.target_batch_time_us,
      self.min_batch_iterations,
      self.max_batch_iterations,
      self.max_sample_time_us,
      @model.BatchPolicy::PerImplementation,
    ),
    1.0,
    @model.OrderPolicy::BalancedBlocks(1),
    @model.OutlierPolicy::ReportOnly,
    @model.ValidationCoverage::EveryDataset,
    self.exploratory,
    self.confirmatory,
  )
  match @runner.validate_protocol(protocol) {
    Ok(validated) => validated
    Err(errors) => abort("invalid protocol: " + errors.length().to_string())
  }
}
