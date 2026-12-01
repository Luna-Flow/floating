// The fixed-point and `exp` routes of `binary_expm1_bounds`
// (`binary_expm1_fast_bounds`, `elementary_pm1.mbt`) against the floating-point
// series they replace (`binary_expm1_fast_enabled` off, the code of
// `binary_expm1_bounds` as it was): the values and flags of `expm1_ctx`,
// `exp2m1_ctx` and `exp10m1_ctx` are the correctly rounded ones, so they must be
// equal; and the enclosures themselves must contain the true value (checked
// against the old enclosure at twice the working precision) and not be wider.

///|
fn pm_next(state : Ref[UInt64]) -> UInt64 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  x
}

///|
/// A coefficient of exactly `bits` bits (top bit set), random below.
fn pm_coefficient(state : Ref[UInt64], bits : Int32) -> BinCoeff {
  let bytes = FixedArray::make((bits + 7) / 8, b'\x00')
  for i in 0..<bytes.length() {
    bytes[i] = (pm_next(state) & 255UL).to_int().to_byte()
  }
  let top = (bits - 1) / 8
  let top_bit = (bits - 1) % 8
  bytes[top] = ((bytes[top].to_int() & ((1 << (top_bit + 1)) - 1)) |
  (1 << top_bit)).to_byte()
  let big = FixedArray::make(bytes.length(), b'\x00')
  for i in 0..<bytes.length() {
    big[i] = bytes[bytes.length() - 1 - i]
  }
  BinCoeff::from_bytes_be(Bytes::from_array(big)[:])
}

///|
/// A positive argument of `precision` bits whose leading bit is at `2^top`.
fn pm_argument(
  state : Ref[UInt64],
  precision : Int32,
  top : Int32,
  negative : Bool,
) -> Binary {
  Binary::make(
    pm_coefficient(state, precision),
    top - precision + 1,
    precision,
    negative~,
  )
}

///|
/// The classes of the argument at `precision` bits: tiny (around the shortcut
/// threshold and far below it), near zero, ordinary, at and around 1/4 and 1/8, large
/// up to the overflow window, with both signs.
fn pm_arguments(state : Ref[UInt64], precision : Int32) -> Array[Binary] {
  let out : Array[Binary] = []
  let tops : Array[Int32] = [
    -2 * precision,
    -precision - 2,
    -precision,
    -(precision / 2) - 4,
    -(precision / 2) - 1,
    -(precision / 2),
    -(precision / 3),
    -20,
    -8,
    -5,
    -4,
    -3,
    -2,
    -1,
    0,
    1,
    2,
    3,
    5,
    7,
    9,
    12,
    20,
  ]
  for top in tops {
    out.push(pm_argument(state, precision, top, false))
    out.push(pm_argument(state, precision, top, true))
  }
  let quarter = Binary::make(BinCoeff::one(), -2, precision)
  let one_ulp = Binary::make(BinCoeff::one(), -2 - precision + 1, precision)
  out.push(quarter)
  out.push(quarter.add(one_ulp))
  out.push(quarter.sub(one_ulp))
  out.push(Binary::make(BinCoeff::one(), -3, precision))
  out.push(Binary::make(BinCoeff::one(), 0, precision))
  out.push(Binary::from_int(3, precision~))
  out.push(Binary::from_int(-7, precision~))
  out
}

///|
fn pm_same(
  label : String,
  new_result : (Binary, BinaryFlags),
  old_result : (Binary, BinaryFlags),
) -> Int32 {
  let (a, af) = new_result
  let (b, bf) = old_result
  if a.identical(b) && a.precision() == b.precision() && af == bf {
    0
  } else {
    println(
      "DIFFERENCE \{label}: new \{a.to_hex()} \{af.inexact()} old \{b.to_hex()} \{bf.inexact()}",
    )
    1
  }
}

///|
fn pm_run(
  operation : Int32,
  x : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match operation {
    0 => x.expm1_ctx(context)
    1 => x.exp2m1_ctx(context)
    _ => x.exp10m1_ctx(context)
  }
}

///|
// oracle: E
// source: the floating-point series of binary_expm1_bounds, the route that these functions had before (binary_expm1_fast_enabled off), run in the same executable; its values are checked by the MPFR 4.2.2 elementary rows of the gate and by the tests of pm1_functions_wbtest.mbt (level A)
// underneath: pm1_functions_wbtest.mbt, expm1_overflow_window_wbtest.mbt and the MPFR 4.2.2 expm1, exp2m1, exp10m1 rows of `just gate binary` (level A)
// shares: nothing
test "expm1, exp2m1 and exp10m1: the fixed-point and exp routes equal the series route on the class grid" {
  let state = Ref(0x3C6EF372FE94F82BUL)
  let mut differences = 0
  let mut cases = 0
  let precisions : Array[Int32] = [
    1, 2, 3, 11, 24, 53, 62, 63, 64, 65, 113, 128, 129, 256, 500, 800, 960, 1000,
    1024, 1100, 1728, 1792, 2048, 2200,
  ]
  for precision in precisions {
    let arguments = pm_arguments(state, precision)
    let modes = if precision <= 256 {
      [
        BinaryRoundingMode::RoundTiesToEven,
        BinaryRoundingMode::RoundTiesToAway,
        BinaryRoundingMode::RoundTowardZero,
        BinaryRoundingMode::RoundTowardPositive,
        BinaryRoundingMode::RoundTowardNegative,
      ]
    } else {
      [
        BinaryRoundingMode::RoundTiesToEven,
        BinaryRoundingMode::RoundTowardPositive,
      ]
    }
    // the series route costs a few million instructions per call from 1000 bits:
    // fewer arguments there
    let count = if precision >= 1000 { 14 } else { arguments.length() }
    for index in 0..<count {
      let x = arguments[index * 7 % arguments.length()]
      for mode in modes {
        let context = BinaryContext::new(precision~, rounding=mode)
        for operation in [0, 1, 2] {
          binary_expm1_fast_enabled.val = false
          let old_result = pm_run(operation, x, context)
          binary_expm1_fast_enabled.val = true
          let new_result = pm_run(operation, x, context)
          differences += pm_same(
            "op \{operation} x=\{x.to_hex()} p=\{precision} \{mode.to_repr()}",
            new_result,
            old_result,
          )
          cases += 1
        }
      }
    }
  }
  // bounded-range contexts: the overflow window and the saturation
  for
    context in [
      BinaryContext::binary16(),
      BinaryContext::binary32(),
      BinaryContext::binary64(),
      BinaryContext::binary128(),
    ] {
    let precision = context.precision()
    for x in pm_arguments(state, precision) {
      for operation in [0, 1, 2] {
        binary_expm1_fast_enabled.val = false
        let old_result = pm_run(operation, x, context)
        binary_expm1_fast_enabled.val = true
        let new_result = pm_run(operation, x, context)
        differences += pm_same(
          "bounded op \{operation} x=\{x.to_hex()} p=\{precision}",
          new_result,
          old_result,
        )
        cases += 1
      }
    }
  }
  println("expm1 family cases \{cases} differences \{differences}")
  assert_eq(differences, 0)
  binary_expm1_fast_enabled.val = true
}

///|
// oracle: E
// source: the floating-point series route at twice the working precision, an enclosure of the true value that is narrower by `work` bits than the one under test; a lower bound above its upper end, or an upper bound below its lower end, is a bound that excludes the true value
// underneath: the MPFR rows of the gate (level A) through the values of the previous test
// shares: nothing
test "expm1 enclosures: the fast route contains the true value and is not wider than the series route" {
  let state = Ref(0xDA3E39CB94B95BDBUL)
  let mut failures = 0
  let mut wider = 0
  let mut min_gain = 1000000L
  let mut min_gain_small = 1000000L
  let mut min_gain_exp = 1000000L
  let mut cases = 0
  for work in [24, 53, 64, 65, 117, 128, 129, 200, 320, 600, 1088, 1100] {
    // arguments that the working precision holds, and wider ones that it rounds
    // (the fast route must decline: both ends differ)
    let arguments = pm_arguments(state, work - 8)
    for extra in [work + 1, 2 * work, 3 * work + 5] {
      for top in [-3 * work, -work, -2, -1, 0, 3] {
        arguments.push(pm_argument(state, extra, top, false))
      }
    }
    for x in arguments {
      if x.is_sign_minus() || x.is_zero() {
        continue
      }
      binary_expm1_fast_enabled.val = false
      let old_bounds = binary_expm1_bounds(x, work)
      let reference = binary_expm1_bounds(x, 2 * work)
      binary_expm1_fast_enabled.val = true
      let new_bounds = binary_expm1_bounds(x, work)
      match (old_bounds, reference, new_bounds) {
        (Some(old), Some(truth), Some(fast)) => {
          cases += 1
          if fast.0.compare(truth.1) > 0 || fast.1.compare(truth.0) < 0 {
            println("EXCLUDES x=\{x.to_hex()} work=\{work}")
            failures += 1
          }
          let old_width = old.1.sub_ctx(
              old.0,
              BinaryContext::new(precision=2 * work),
            ).0
          let new_width = fast.1.sub_ctx(
              fast.0,
              BinaryContext::new(precision=2 * work),
            ).0
          let gain = binary_top_bound(old_width) - binary_top_bound(new_width)
          if binary_top_bound(x) >= -1L &&
            x.precision() < work &&
            gain < min_gain_exp {
            min_gain_exp = gain
          }
          if binary_top_bound(x) >= -2L &&
            x.precision() < work &&
            gain < min_gain {
            min_gain = gain
          }
          if binary_top_bound(x) < -2L &&
            binary_top_bound(x) > -work.to_int64() / 2L - 4L &&
            x.precision() < work &&
            gain < min_gain_small {
            min_gain_small = gain
          }
          if new_width.compare(old_width) > 0 {
            wider += 1
            println("WIDER x=\{x.to_hex()} work=\{work}")
          }
        }
        _ => ()
      }
    }
  }
  println(
    "expm1 enclosures cases \{cases} excluding \{failures} wider than the series route \{wider} narrowest gain in bits: x >= 1/8 \{min_gain}, smaller \{min_gain_small}, x >= 1/4 (exp route) \{min_gain_exp}",
  )
  assert_eq(failures, 0)
  assert_eq(wider, 0)
  // the fast route is at least two bits narrower than the series route for x >= 1/8
  assert_true(min_gain >= 2L)
  binary_expm1_fast_enabled.val = true
}

///|
// oracle: E
// source: the floating-point series route at twice the working precision (an enclosure of the true value narrower by `work` bits); many arguments below 1/4 at small working precisions; this test checks containment only and does not pin the slack or the last term of the upper end (both are looser than the proof needs: expm1_family_rows_check_wbtest.mbt pins the integers)
// underneath: elementary_fixed_series_nonjs_wbtest.mbt (the contract of fixed_exp_series: S <= 2^F exp(y) <= S + t_n + 3 n + 3, checked against BigInt, level A)
// shares: nothing
test "expm1 small-argument enclosures contain the true value at working precisions 4 to 47" {
  let state = Ref(0x9E3779B97F4A7C15UL)
  let mut failures = 0
  let mut cases = 0
  for work in 4..<48 {
    for _ in 0..<400 {
      let bits = 1 + (pm_next(state) % work.to_uint64()).to_int()
      let top = -2 - (pm_next(state) % (work / 2 + 2).to_uint64()).to_int()
      let x = pm_argument(state, bits, top, false)
      binary_expm1_fast_enabled.val = false
      let truth = binary_expm1_bounds(x, 2 * work + 16)
      binary_expm1_fast_enabled.val = true
      let fast = binary_expm1_bounds(x, work)
      match (truth, fast) {
        (Some(reference), Some(bounds)) => {
          cases += 1
          if bounds.0.compare(reference.1) > 0 ||
            bounds.1.compare(reference.0) < 0 {
            println("EXCLUDES x=\{x.to_hex()} work=\{work}")
            failures += 1
          }
        }
        _ => ()
      }
    }
  }
  println("expm1 small enclosures cases \{cases} excluding \{failures}")
  assert_eq(failures, 0)
  binary_expm1_fast_enabled.val = true
}
