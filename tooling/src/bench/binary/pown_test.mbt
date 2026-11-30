///|
struct PownInput {
  base : @bin.Binary
  exponent : Int32
  context : @bin.BinaryContext
}

///|
/// The four bases of the integer-power route review: a coefficient of two bits,
/// a full 53-bit coefficient, a power of two and ten (5 * 2^1).
fn pown_bases() -> Array[(String, Double)] {
  [("c3", 3.0), ("c1.1", 1.1), ("pow2", 8.0), ("ten", 10.0)]
}

///|
fn pown_exponents() -> Array[Int32] {
  [1, 2, 3, 5, 8, 13, 20, 30, 38, 39, 40]
}

///|
fn pown_spec(
  name : String,
  value : Double,
) -> @runner.BenchSpec[
  Int32,
  PownInput,
  PownInput,
  @bin.Binary,
  @bin.Binary,
  Unit,
  @bin.Binary?,
  @bin.Binary?,
] {
  @benchkit.immutable_bench(
    "binary/pown/" + name,
    "pown:" + name,
    pown_exponents(),
    exponent => "n" + exponent.to_string(),
    context => {
      base: @bin.Binary::from_double(value, precision=53),
      exponent: context.dataset_key.scale,
      context: @bin.BinaryContext::new(precision=53),
    },
    input => name + ":" + input.exponent.to_string(),
    [
      @runner.Implementation::stateless("core/binary", "0.12.0", input => {
        @model.OperationResult::completed(
          input.base.pown_ctx(input.exponent, input.context).0,
          (),
        )
      }),
    ],
    // Timing harness check, no validation claim (level S): the reference is the
    // library function that the implementation times. The correctness oracles
    // of pown are the class tests in library/src/binary/pown_route_classes_wbtest.mbt.
    input => input.base.pown_ctx(input.exponent, input.context).0,
    (expected, actual) => actual.compare(expected) == 0,
    input => input.exponent.to_string(),
    value => value.to_hex(),
  )
}

///|
// oracle: S
// source: no expected value: the block only requires that each benchmark spec compiles (the unwrap of the compile
//   result), so the verdict is the absence of a compile error
// shares: pown_spec and BenchSpec::compile (the code under test)
test "pown benchmark plans compile" {
  for pair in pown_bases() {
    ignore(pown_spec(pair.0, pair.1).compile().unwrap())
  }
}
