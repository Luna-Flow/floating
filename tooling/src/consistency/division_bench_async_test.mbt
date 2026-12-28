///|
priv struct DivisionBenchInput {
  tag : String
  left : @binary.Binary
  right : @binary.Binary
}

///|
/// Fixed seed, exact width, odd coefficient. Flip bit 1 for a distinct
/// operand with the same leading word, forcing the prefix test to defer.
fn division_bench_value(
  bits : Int32,
  seed : UInt64,
  flip~ : Bool = false,
) -> @binary.Binary {
  let mut state = seed
  let bytes = Bytes::makei(bits / 8, i => {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    let mut high = state >> 56
    if i == 0 {
      high = high | 128UL
    }
    if i + 1 == bits / 8 {
      high = (high | 1UL) ^ (if flip { 2UL } else { 0UL })
    }
    high.to_byte()
  })
  @binary.Binary::make(@binary.BinCoeff::from_bytes_be(bytes[:]), 0, bits)
}

///|
/// ASSUME_RH_DIV_BENCH=probe checks the cases and compiles the plan.
/// ASSUME_RH_DIV_BENCH=run also measures both implementations.
#skip("performance benchmark")
// oracle: S
// source: consistency only. Independent quotient tests live in experimental/assume_rh.
// shares: the reference is the stable implementation, also used on fallback.
async test "mixed-precision binary division" {
  let timed = match @env.get_env_var("ASSUME_RH_DIV_BENCH") {
    None => return ()
    Some("probe") => false
    Some("run") => true
    Some(_) => abort("ASSUME_RH_DIV_BENCH must be probe or run")
  }
  let ctx = @binary.BinaryContext::new(precision=53)
  let stable = fn(input : DivisionBenchInput) {
    input.left.div_ctx(input.right, ctx)
  }
  let candidate = fn(input : DivisionBenchInput) {
    @assume_rh.div_ctx(input.left, input.right, ctx)
  }
  let inputs : Array[DivisionBenchInput] = []
  for bits in [256, 2048, 8192] {
    for i in 0..<4 {
      let seed = 20261228UL + (bits + i).to_uint64()
      let left = division_bench_value(bits, seed)
      let right = if i == 0 {
        division_bench_value(bits, seed, flip=true)
      } else {
        division_bench_value(bits, seed ^ 0x9e3779b97f4a7c15UL)
      }
      let tag = if i == 0 { "fallback-\{bits}" } else { "random-\{bits}-\{i}" }
      let input : DivisionBenchInput = { tag, left, right, }
      assert_eq(left.coefficient().bit_length(), bits)
      assert_eq(right.coefficient().bit_length(), bits)
      let expected = stable(input)
      let actual = candidate(input)
      assert_true(expected.0.identical(actual.0))
      assert_eq(expected.1, actual.1)
      println(
        "DIV_BENCH=\{tag}|\{actual.0.to_hex()}|inexact=\{actual.1.inexact()}",
      )
      inputs.push(input)
    }
  }
  let id = "assume_rh/div_ctx/p53"
  let label = fn(input : DivisionBenchInput) { input.tag }
  let spec = @benchkit.immutable_bench(
    id,
    id,
    inputs,
    label,
    context => context.dataset_key.scale,
    label,
    [
      @runner.Implementation::stateless("stable", "1", input => {
        @model.OperationResult::completed(stable(input), ())
      }),
      @runner.Implementation::stateless("assume_rh", "1", input => {
        @model.OperationResult::completed(candidate(input), ())
      }),
    ],
    stable,
    (expected, actual) => {
      expected.0.identical(actual.0) && expected.1 == actual.1
    },
    label,
    actual => actual.0.to_hex(),
  )
  if !timed {
    ignore(spec.compile().unwrap())
    return
  }
  let detected = @env_detect.detect(
    compiler_flags="moon --release",
    dtype_abi="binary",
    concurrency=1,
  )
  let stream = @event.streaming_jsonl(
    line => println("MAREMARK_JSONL=" + line),
    "stdout://bench/" + id,
  )
  let summary = @benchkit.run(
    spec,
    detected.snapshot,
    stream,
    20261228UL,
    @runner.ProtocolPreset::Development.validated(),
  )
  assert_eq(summary.failed_count, 0)
}
