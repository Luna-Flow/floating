// The coefficient route of `add_ctx`, `sub_ctx`, `mul_ctx` and `div_ctx`
// (`bin_finish_ctx_coeff_nonjs.mbt`) against the general route
// (`binary_ctx_coeff_route_enabled` off: `add_ctx_general`, `mul_ctx_general`,
// `div_ctx_general` on `Coeff`s and `binary_round_dyadic` / `binary_round_rational`):
// the same value, the same representation (precision label included) and the same
// flags, for every rounding mode, operand precisions and context precisions around
// 1, 2, 62, 63, 64, 65, 113, 127, 128, 129, operands of full width, all ones, a power
// of two and a short coefficient, every exponent gap of the operands from -(p + 6)
// to p + 6 and far apart, exact cancellation, and exponents near the limits of the
// fast routes.

///|
fn cc_next(state : Ref[UInt64]) -> UInt64 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  x
}

///|
/// A coefficient of exactly `bits` bits of the given shape: 0 random with the top
/// bit set, 1 all ones, 2 a power of two, 3 a power of two plus one, 4 all ones
/// with the lowest bit clear, 5 a short random one (at most 20 bits).
fn cc_coefficient(state : Ref[UInt64], bits : Int32, shape : Int32) -> BinCoeff {
  let bytes = FixedArray::make((bits + 7) / 8, b'\x00')
  for i in 0..<bytes.length() {
    bytes[i] = (cc_next(state) & 255UL).to_int().to_byte()
  }
  let top_byte = (bits - 1) / 8
  let top_bit = (bits - 1) % 8
  // clear above the top bit, set the top bit
  bytes[top_byte] = ((bytes[top_byte].to_int() & ((1 << (top_bit + 1)) - 1)) |
  (1 << top_bit)).to_byte()
  // bytes are little-endian here; the first byte holds the lowest bits
  match shape {
    1 | 4 => {
      for i in 0..<bytes.length() {
        bytes[i] = b'\xff'
      }
      bytes[top_byte] = ((1 << (top_bit + 1)) - 1).to_byte()
      if shape == 4 {
        bytes[0] = (bytes[0].to_int() & 254).to_byte()
      }
    }
    2 | 3 => {
      for i in 0..<bytes.length() {
        bytes[i] = b'\x00'
      }
      bytes[top_byte] = (1 << top_bit).to_byte()
      if shape == 3 {
        bytes[0] = (bytes[0].to_int() | 1).to_byte()
      }
    }
    _ => ()
  }
  let big_endian = FixedArray::make(bytes.length(), b'\x00')
  for i in 0..<bytes.length() {
    big_endian[i] = bytes[bytes.length() - 1 - i]
  }
  BinCoeff::from_bytes_be(Bytes::from_array(big_endian)[:])
}

///|
fn cc_operand(
  state : Ref[UInt64],
  precision : Int32,
  shape : Int32,
  exponent : Int32,
  negative : Bool,
) -> Binary {
  let bits = if shape == 5 {
    Int32::min(precision, 1 + (cc_next(state) % 20UL).to_int())
  } else {
    precision
  }
  Binary::make(
    cc_coefficient(state, bits, shape),
    exponent,
    precision,
    negative~,
  )
}

///|
fn cc_same(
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
      "DIFFERENCE \{label}: new \{a.to_hex()} p=\{a.precision()} \{af.inexact()} old \{b.to_hex()} p=\{b.precision()} \{bf.inexact()}",
    )
    1
  }
}

///|
let cc_modes : Array[BinaryRoundingMode] = [
  BinaryRoundingMode::RoundTiesToEven,
  BinaryRoundingMode::RoundTiesToAway,
  BinaryRoundingMode::RoundTowardZero,
  BinaryRoundingMode::RoundTowardPositive,
  BinaryRoundingMode::RoundTowardNegative,
]

///|
let cc_precisions : Array[Int32] = [
  1, 2, 24, 53, 62, 63, 64, 65, 113, 127, 128, 129, 192, 256,
]

///|
fn cc_run(
  operation : Int32,
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match operation {
    0 => left.add_ctx(right, context)
    1 => left.sub_ctx(right, context)
    2 => left.mul_ctx(right, context)
    _ => left.div_ctx(right, context)
  }
}

///|
/// Runs both routes on one case; returns 1 when they differ.
fn cc_case(
  operation : Int32,
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> Int32 {
  binary_ctx_coeff_route_enabled.val = false
  let old_result = cc_run(operation, left, right, context)
  binary_ctx_coeff_route_enabled.val = true
  let new_result = cc_run(operation, left, right, context)
  cc_same(
    "op \{operation} \{left.to_hex()} p=\{left.precision()} \{right.to_hex()} p=\{right.precision()} ctx p=\{context.precision()} \{context.rounding().to_repr()}",
    new_result,
    old_result,
  )
}

///|
// oracle: E
// source: the general route of the same operations, run in the same executable with the coefficient route switched off; it is itself checked against exact rational arithmetic by arith_rows_check_wbtest.mbt
// underneath: arith_rows_check_wbtest.mbt "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" (level A, rows of tools/generate_arith_rows.py, add_ctx, mul_ctx and div_ctx at p = 2 to 4097, five modes)
// shares: nothing
test "coefficient route of add_ctx and sub_ctx equals the general route on the class-boundary grid" {
  let state = Ref(0x9E3779B97F4A7C15UL)
  let mut differences = 0
  let mut cases = 0
  for operand_precision in cc_precisions {
    for context_precision in cc_precisions {
      for shape in [0, 1, 2, 3, 4, 5] {
        // every exponent gap of the leading bits from -(p + 6) to p + 6, and far
        let gaps : Array[Int32] = []
        for gap in -(context_precision + 6)..<=(context_precision + 6) {
          gaps.push(gap)
        }
        gaps.push(2 * context_precision + 10)
        gaps.push(-(2 * context_precision + 10))
        gaps.push(1000)
        gaps.push(-1000)
        for gap in gaps {
          let negative_pair = [(false, false), (true, false), (false, true)]
          let pair = negative_pair[(cc_next(state) % 3UL).to_int()]
          let mode = cc_modes[(cc_next(state) % 5UL).to_int()]
          let context = BinaryContext::new(
            precision=context_precision,
            rounding=mode,
          )
          let base = (cc_next(state) % 61UL).to_int() - 30
          let left = cc_operand(state, operand_precision, shape, base, pair.0)
          let right_shape = (cc_next(state) % 6UL).to_int()
          let right_exponent = base + gap - 3
          let right = cc_operand(
            state,
            operand_precision,
            right_shape,
            right_exponent,
            pair.1,
          )
          for operation in [0, 1] {
            differences += cc_case(operation, left, right, context)
            cases += 1
          }
          // all five modes on the same operands
          if gap >= -3 && gap <= 3 {
            for other in cc_modes {
              let context = BinaryContext::new(
                precision=context_precision,
                rounding=other,
              )
              differences += cc_case(0, left, right, context)
              differences += cc_case(1, left, right, context)
              cases += 2
            }
          }
        }
      }
    }
  }
  // exact cancellation and one-ulp differences
  for operand_precision in cc_precisions {
    for shape in [0, 1, 2, 3, 4] {
      let left = cc_operand(state, operand_precision, shape, -7, false)
      for context_precision in cc_precisions {
        for mode in cc_modes {
          let context = BinaryContext::new(
            precision=context_precision,
            rounding=mode,
          )
          differences += cc_case(1, left, left, context)
          differences += cc_case(0, left, left.neg(), context)
          differences += cc_case(
            1,
            left,
            left.next_up_ctx(BinaryContext::new(precision=operand_precision)).0,
            context,
          )
          cases += 3
        }
      }
    }
  }
  // exponents near the limits of the fast routes
  for
    exponent in [
      binary_fast_exponent_limit,
      binary_fast_exponent_limit + 1,
      -binary_fast_exponent_limit,
      -binary_fast_exponent_limit - 1,
      1000000000,
      -1000000000,
    ] {
    for operand_precision in [53, 64, 65, 129] {
      let left = cc_operand(state, operand_precision, 0, exponent, false)
      let right = cc_operand(state, operand_precision, 0, exponent, true)
      for context_precision in [53, 64, 65, 129] {
        for mode in cc_modes {
          let context = BinaryContext::new(
            precision=context_precision,
            rounding=mode,
          )
          differences += cc_case(0, left, right, context)
          differences += cc_case(1, left, right, context)
          cases += 2
        }
      }
    }
  }
  println("add_ctx/sub_ctx cases \{cases} differences \{differences}")
  assert_eq(differences, 0)
  binary_ctx_coeff_route_enabled.val = true
}

///|
// oracle: E
// source: the general route of the same operations, run in the same executable with the coefficient route switched off; it is itself checked against exact rational arithmetic by arith_rows_check_wbtest.mbt
// underneath: arith_rows_check_wbtest.mbt "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" (level A, rows of tools/generate_arith_rows.py, add_ctx, mul_ctx and div_ctx at p = 2 to 4097, five modes)
// shares: nothing
test "coefficient route of mul_ctx and div_ctx equals the general route on the class-boundary grid" {
  let state = Ref(0xD1B54A32D192ED03UL)
  let mut differences = 0
  let mut cases = 0
  for operand_precision in cc_precisions {
    for context_precision in cc_precisions {
      for shape in [0, 1, 2, 3, 4, 5] {
        for right_shape in [0, 1, 2, 3, 4, 5] {
          for round in 0..<3 {
            let mode = cc_modes[((cc_next(state) % 5UL).to_int() + round) % 5]
            let context = BinaryContext::new(
              precision=context_precision,
              rounding=mode,
            )
            let right_precision = [operand_precision, 53, 129][(cc_next(state) %
              3UL).to_int()]
            let left = cc_operand(
              state,
              operand_precision,
              shape,
              (cc_next(state) % 201UL).to_int() - 100,
              cc_next(state) % 2UL == 0UL,
            )
            let right = cc_operand(
              state,
              right_precision,
              right_shape,
              (cc_next(state) % 201UL).to_int() - 100,
              cc_next(state) % 2UL == 0UL,
            )
            for operation in [2, 3] {
              differences += cc_case(operation, left, right, context)
              cases += 1
            }
            if round == 0 {
              for other in cc_modes {
                let context = BinaryContext::new(
                  precision=context_precision,
                  rounding=other,
                )
                for operation in [2, 3] {
                  differences += cc_case(operation, left, right, context)
                  cases += 1
                }
              }
            }
          }
        }
      }
    }
  }
  // exact quotients, products of powers of two, a divisor of one bit
  for operand_precision in cc_precisions {
    for context_precision in cc_precisions {
      for mode in cc_modes {
        let context = BinaryContext::new(
          precision=context_precision,
          rounding=mode,
        )
        let a = cc_operand(state, operand_precision, 0, -3, false)
        let b = cc_operand(state, operand_precision, 5, 4, true)
        let product = a.mul(b)
        differences += cc_case(3, product, b, context)
        differences += cc_case(3, a, a, context)
        differences += cc_case(
          2,
          a,
          Binary::make(BinCoeff::one(), 17, 2),
          context,
        )
        differences += cc_case(
          3,
          a,
          Binary::make(BinCoeff::one(), -9, 2),
          context,
        )
        cases += 4
      }
    }
  }
  println("mul_ctx/div_ctx cases \{cases} differences \{differences}")
  assert_eq(differences, 0)
  binary_ctx_coeff_route_enabled.val = true
}
