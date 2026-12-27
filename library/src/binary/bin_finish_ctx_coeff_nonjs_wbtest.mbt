// The coefficient route of `add_ctx`, `sub_ctx`, `mul_ctx` and `div_ctx`
// (`bin_finish_ctx_coeff_nonjs.mbt`) against the general route
// (`binary_ctx_coeff_route_enabled` off: `add_ctx_general`, `mul_ctx_general`,
// `div_ctx_general` on `Coeff`s and `binary_round_dyadic` / `binary_round_rational`):
// the same value, the same representation (precision label included) and the same
// flags, for every rounding mode, operand precisions and context precisions around
// 1, 2, 62, 63, 64, 65, 113, 127, 128, 129, operands of full width, all ones, a power
// of two and a short coefficient, every exponent gap of the operands from -(p + 6)
// to p + 6 and far apart, exact cancellation, and exponents near the limits of the
// fast routes. Two of the properties are pinned by this comparison alone and not by
// the rows of `arith_rows_check_wbtest.mbt`: the context precision of `div_ctx` and
// the sign of `sub_ctx`. The route applies only in the default exponent range:
// the tests with a bounded range check that the guard keeps it from losing
// overflow, underflow and the subnormal rounding, and the tests at 1,048,576 and
// 1,048,577 bits that a context above the limit of the coefficient routes gives the
// general result.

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

///|
/// The contexts of a bounded exponent range: a precision from 63 bits up and an
/// `e_max` of a few hundred to a few thousand; `try_new` leaves out what it refuses.
fn cc_bounded_contexts() -> Array[BinaryContext] {
  let contexts : Array[BinaryContext] = []
  for emax in [3, 8, 50, 100, 1000, 3000, 16383] {
    for precision in [62, 63, 64, 65, 113, 129, 200, 256, 300] {
      for mode in cc_modes {
        for
          tininess in [
            TininessDetection::AfterRounding,
            TininessDetection::BeforeRounding,
          ] {
          match
            BinaryContext::try_new(
              precision~,
              e_max=emax,
              rounding=mode,
              tininess~,
            ) {
            Ok(context) => contexts.push(context)
            Err(_) => ()
          }
        }
      }
    }
  }
  contexts
}

///|
/// Leading-bit exponents near both ends of the range of `context`, for operands
/// of `bits` bits: the exponent of the lowest bit `e` puts the top at `e + bits`.
fn cc_end_exponents(context : BinaryContext, bits : Int32) -> Array[Int32] {
  let emax = context.e_max()
  let emin = context.e_min()
  [
    emin - bits - 2,
    emin - bits,
    emin - bits + 2,
    emin - bits / 2,
    emin - 1,
    emax - bits - 3,
    emax - bits,
    emax - bits + 1,
    emax - bits + 3,
    emax - bits / 2,
  ]
}

///|
// oracle: E
// source: the general route of the same operations in the same executable (route switched off), which carries the overflow, underflow and subnormal rules of IEEE 754-2019 4.3, 7.4 and 7.5 and is checked against them by arith_rows_check_wbtest.mbt (level A, the interchange formats and the bounded e_max rows)
// underneath: arith_rows_check_wbtest.mbt "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" (level A)
// shares: nothing
test "coefficient route in bounded-range contexts equals the general route: overflow, underflow, subnormal" {
  let state = Ref(0xA0761D6478BD642FUL)
  let mut differences = 0
  let mut cases = 0
  for context in cc_bounded_contexts() {
    let bits = Int32::min(context.precision(), 256)
    for shape in [0, 1, 3] {
      let exponents = cc_end_exponents(context, bits)
      for index in 0..<exponents.length() {
        let left = cc_operand(state, bits, shape, exponents[index], false)
        // sums and differences: the partner within a few bits below, cancelling
        for gap in [0, 1, 2, 3, bits / 2, bits, bits + 4] {
          let right = cc_operand(
            state,
            bits,
            (cc_next(state) % 4UL).to_int(),
            exponents[index] - gap,
            cc_next(state) % 2UL == 0UL,
          )
          for operation in [0, 1] {
            differences += cc_case(operation, left, right, context)
            cases += 1
          }
        }
        // products and quotients: the second exponent puts the result near an end
        for
          other in [
            -exponents[index],
            -exponents[index] - bits,
            context.e_max() - exponents[(index + 3) % exponents.length()],
            exponents[(index + 5) % exponents.length()],
          ] {
          let right = cc_operand(state, bits, shape, other, index % 2 == 0)
          for operation in [2, 3] {
            differences += cc_case(operation, left, right, context)
            cases += 1
          }
        }
      }
    }
  }
  println("bounded-range cases \{cases} differences \{differences}")
  assert_eq(differences, 0)
  binary_ctx_coeff_route_enabled.val = true
}

///|
// oracle: A
// source: hand derivation from IEEE 754-2019 7.5: a + (-0.75 a) = 0.25 a, a = c 2^-1198 with c of 198 bits (so a is about 2^-1000) and 0.75 a = 3 c 2^-1200 of at most 200 bits, e_max = 1000 (e_min = -999, subnormal spacing 2^-1198 at 200 bits): 0.25 a = c 2^-1200 has its lowest bit at 2^-1200, below the spacing, so the result is tiny and inexact, underflow and inexact are both raised, and the result is the value rounded to the spacing (a multiple of 2^-1198), where the route without the range guard returned the unrounded value with no flag
// shares: Binary::make and Binary::mul_ctx (general route, default range) build the operand 0.75 a
test "add_ctx, sub_ctx, mul_ctx and div_ctx of 200-bit operands near the end of an e_max = 1000 range" {
  let state = Ref(0x1234567887654321UL)
  let context = BinaryContext::new(precision=200, e_max=1000)
  // a = c 2^-1198 with c of 198 bits; 0.75 a = 3 c 2^-1200 has at most 200 bits, so
  // the sum has operands of 198 and 200 bits (more than two words) in a context
  // of 200 bits, and the route would take it
  let coefficient = cc_coefficient(state, 198, 0)
  let a = Binary::make(coefficient, -1198, 200)
  let b = Binary::make(BinCoeff::from_uint64(3UL), 0, 2).mul_ctx(
    Binary::make(coefficient, -1200, 200),
    BinaryContext::new(precision=200),
  ).0.neg()
  // the sum, both ways to write it
  for result in [a.add_ctx(b, context), a.sub_ctx(b.neg(), context)] {
    let (value, flags) = result
    assert_true(flags.underflow())
    assert_true(flags.inexact())
    // a multiple of the subnormal spacing 2^-1198: lowest set bit at 2^-1198 or above
    assert_true(value.exponent2() >= -1198)
  }
  // a product that underflows: a * a is about 2^-2000
  let (product, product_flags) = a.mul_ctx(a, context)
  assert_true(product_flags.underflow())
  assert_true(product_flags.inexact())
  assert_true(product.is_zero() || product.exponent2() >= -1198)
  binary_ctx_coeff_route_enabled.val = false
  let general = (
    a.add_ctx(b, context),
    a.mul_ctx(a, context),
    a.div_ctx(Binary::make(coefficient, -2400, 200), context),
  )
  binary_ctx_coeff_route_enabled.val = true
  let route = (
    a.add_ctx(b, context),
    a.mul_ctx(a, context),
    a.div_ctx(Binary::make(coefficient, -2400, 200), context),
  )
  assert_eq(cc_same("sum", route.0, general.0), 0)
  assert_eq(cc_same("product", route.1, general.1), 0)
  assert_eq(cc_same("quotient", route.2, general.2), 0)
}

///|
// oracle: E
// source: the general route of the same operations in the same executable (route switched off); the operands are cheap (one to three words) and the result is exact or a long quotient
// underneath: arith_rows_check_wbtest.mbt (level A) up to p = 4097; there is no committed A-level row above 1,048,576 bits
// shares: nothing
test "coefficient route at 1,048,576 bits and above equals the general route" {
  let state = Ref(0x5851F42D4C957F2DUL)
  let mut differences = 0
  for precision in [1048575, 1048576, 1048577, 1048600] {
    for
      mode in [
        BinaryRoundingMode::RoundTiesToEven,
        BinaryRoundingMode::RoundTowardPositive,
        BinaryRoundingMode::RoundTowardZero,
      ] {
      let context = BinaryContext::new(precision~, rounding=mode)
      // a quotient of small operands (the route takes every quotient)
      let three = Binary::from_int(3)
      let five = Binary::from_int(5)
      differences += cc_case(3, three, five, context)
      differences += cc_case(3, five.neg(), three, context)
      // wide operands of 130 bits whose sum is far apart (a gap above precision + 3)
      let wide = cc_operand(state, 130, 0, 0, false)
      let tiny = cc_operand(state, 130, 0, -(precision + 200), true)
      differences += cc_case(0, wide, tiny, context)
      differences += cc_case(1, wide, tiny, context)
      // a product of two two-word operands
      let left = cc_operand(state, 128, 0, -50, false)
      let right = cc_operand(state, 128, 1, 7, true)
      differences += cc_case(2, left, right, context)
    }
  }
  assert_eq(differences, 0)
  binary_ctx_coeff_route_enabled.val = true
}

///|
/// After a call of the route (taken or declined) the next operation, an exact and
/// an inexact one whose flags are derived by hand (`fr_cases`), still has its
/// own evidence: nothing of the call before is carried over.
fn cc_next_flags_are_its_own() -> Unit raise {
  let cases = fr_cases(BinaryRoundingMode::RoundTiesToEven)
  fr_check(cases[0], "exact after a route call")
  fr_check(cases[1], "inexact after a route call")
}

///|
// oracle: A
// source: derivation by hand in `fr_cases` (binary_finish_result_nonjs_wbtest.mbt): a product of 139 bits is exact at p = 139 and an inexact tie at p = 138; after every call of the route, taken or declined, the next exact operation reports no flag and the next inexact one reports inexact. This replaces the check that the finisher's record word (`binary_finish_state`, removed by #961) is back to 0, a speed property of that record; the evidence is now a result of the call, so the property left to check is that no earlier call changes the evidence of a later one
// shares: Coeff::add and shift_left build the operands and the expected values; the operations under test are add_ctx, sub_ctx, mul_ctx and div_ctx
test "no evidence outlives a route call: the next operation reports its own flags" {
  let state = Ref(0x2545F4914F6CDD1DUL)
  cc_next_flags_are_its_own()
  let wide = cc_operand(state, 200, 0, -300, false)
  let other = cc_operand(state, 200, 3, -280, true)
  for
    context in [
      BinaryContext::new(precision=200),
      BinaryContext::new(
        precision=200,
        rounding=BinaryRoundingMode::RoundTowardZero,
      ),
      BinaryContext::new(precision=200, e_max=1000),
      BinaryContext::new(precision=63),
    ] {
    for operation in [0, 1, 2, 3] {
      ignore(cc_run(operation, wide, other, context))
      cc_next_flags_are_its_own()
    }
  }
  // a declined route: operands of one word, a bounded range, a zero
  ignore(
    Binary::from_int(3).add_ctx(
      Binary::from_int(5),
      BinaryContext::new(precision=200),
    ),
  )
  cc_next_flags_are_its_own()
  ignore(wide.add_ctx(Binary::zero(), BinaryContext::new(precision=200)))
  cc_next_flags_are_its_own()
}

///|
// oracle: E
// source: the general route of the same operation (`div_ctx_general`), run in the same executable with the coefficient route switched off; it is itself checked against exact rational arithmetic by arith_rows_check_wbtest.mbt
// underneath: arith_rows_check_wbtest.mbt "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" (level A, rows of tools/generate_arith_rows.py, div_ctx at p = 2 to 4097, five modes)
// shares: nothing
test "div_ctx of an exact quotient equals the general route: gaps around one limb, contexts around the quotient width" {
  let state = Ref(0x9E3779B97F4A7C15UL)
  let mut differences = 0
  let mut cases = 0
  let mut exact_cases = 0
  for
    quotient_bits in [
      1, 2, 33, 63, 64, 65, 66, 127, 128, 129, 191, 192, 193, 255, 256, 257, 300,
      700,
    ] {
    for divisor_bits in [2, 63, 64, 65, 128, 129, 200, 520] {
      for shape in [0, 1, 2] {
        let quotient = cc_coefficient(state, quotient_bits, shape)
        let divisor = cc_coefficient(state, divisor_bits, 0)
        let product = BinCoeff::from_kernel(
          quotient.to_kernel().mul(divisor.to_kernel()),
        )
        let dividend_bits = product.bit_length()
        // the dividend itself, one above and one below (remainder 1 and
        // divisor - 1 of the same quotient width), at every direction
        let dividends = [
          product,
          BinCoeff::from_kernel(
            product.to_kernel().add(BinCoeff::one().to_kernel()),
          ),
          BinCoeff::from_kernel(
            product
            .to_kernel()
            .sub_checked(BinCoeff::one().to_kernel())
            .unwrap(),
          ),
        ]
        for variant in 0..<3 {
          let dividend = dividends[variant]
          if dividend.is_zero() {
            continue
          }
          let width = Int32::max(dividend_bits, dividend.bit_length())
          for
            context_precision in [
              1,
              2,
              quotient_bits - 1,
              quotient_bits,
              quotient_bits + 1,
              53,
              width,
              width + divisor_bits + 4,
              3 * width,
            ] {
            if context_precision < 1 {
              continue
            }
            for mode in cc_modes {
              let negative_left = cc_next(state) % 2UL == 0UL
              let negative_right = cc_next(state) % 2UL == 0UL
              let context = BinaryContext::new(
                precision=context_precision,
                rounding=mode,
              )
              let left = Binary::make(
                dividend,
                (cc_next(state) % 201UL).to_int() - 100,
                width,
                negative=negative_left,
              )
              let right = Binary::make(
                divisor,
                (cc_next(state) % 201UL).to_int() - 100,
                divisor_bits,
                negative=negative_right,
              )
              differences += cc_case(3, left, right, context)
              cases += 1
              if variant == 0 {
                exact_cases += 1
              }
            }
          }
        }
      }
    }
  }
  println(
    "exact-first div_ctx cases \{cases} (exact quotients \{exact_cases}) differences \{differences}",
  )
  assert_eq(differences, 0)
  assert_true(exact_cases > 1000)
  binary_ctx_coeff_route_enabled.val = true
}

///|
// oracle: A
// source: Let M = 2^512 - 1. For d from 3 through 65, upward rounding of M(2^d + 1) gives (2^d + 1)2^512 and upward rounding of M(2^d - 1) gives (2^d - 1)2^512. The gaps to these ceilings are 2^d + 1 and 2^d - 1, below the respective spacings 2^(d+1) and 2^d. For d >= 515 the smaller term is below one ulp of M*2^d. Negating both inputs and reversing the direction negates the result.
// shares: cc_coefficient constructs all-ones or two-set-bit integers, Binary::make attaches exact exponents. Neither the window nor an arithmetic operation computes the expected values.
test "wide sums reserve the carry and retain directed rounding at the window edges" {
  let state = Ref(1UL)
  let p = 512
  for negative in [false, true] {
    let mode = if negative {
      BinaryRoundingMode::RoundTowardNegative
    } else {
      BinaryRoundingMode::RoundTowardPositive
    }
    let ctx = BinaryContext::new(precision=p, rounding=mode)
    let b = cc_operand(state, p, 1, 0, negative)
    for d in [3, 4, 16, 62, 63, 64, 65, 515, 516, 574, 575, 576] {
      let a = cc_operand(state, p, 1, d, negative)
      let upper = if d < p {
        Binary::make(cc_coefficient(state, d + 1, 3), p, p, negative~)
      } else {
        Binary::make(BinCoeff::from_uint64(1UL), p + d, p, negative~)
      }
      let lower = if d < p {
        Binary::make(cc_coefficient(state, d, 1), p, p, negative~)
      } else {
        a
      }
      let (sum, sf) = a.add_ctx(b, ctx)
      let (difference, df) = a.sub_ctx(b, ctx)
      assert_true(sum.identical(upper))
      assert_true(difference.identical(lower))
      assert_true(sf.inexact() && df.inexact())
    }
  }
}

///|
// oracle: B
// source: with d=2^511+1 and q=2^512+1, (d*q+2)/d lies strictly between q and q+1. In this binade the step at p bits is 2^(513-p). Core BigInt division on this grid gives the lower neighbor, with a nonzero remainder because d is odd.
// shares: BinCoeff::parse and Binary::make convert exact integers, Binary::identical compares the result.
// primitives: core BigInt multiplication, shifts and Euclidean division are independent of the coefficient kernel.
test "wide directed division retains a short exact result and continues on the remainder" {
  let d = (1N << 511) + 1N
  let q = (1N << 512) + 1N
  let n = d * q
  let make = fn(x : BigInt, e : Int32, p : Int32) {
    Binary::make(BinCoeff::parse(x.to_string()).unwrap(), e, p)
  }
  let divisor = make(d, 0, 512)
  let exact = make(n, 0, 1024)
  let neighbor = make(n + 2N, 0, 1024)
  // The prefix scale p + 2 - 512 modulo 64 crosses a limb boundary.
  for p in [1533, 1534, 1535, 3072] {
    let shift = p - 513
    let floor = ((n + 2N) << shift) / d
    for up in [false, true] {
      let context = BinaryContext::new(
        precision=p,
        rounding=if up { RoundTowardPositive } else { RoundTowardNegative },
      )
      let (value, flags) = exact.div_ctx(divisor, context)
      assert_true(value.identical(make(q, 0, p)))
      assert_eq(flags, BinaryFlags::new())
      let (rounded, status) = neighbor.div_ctx(divisor, context)
      let expected = if up { floor + 1N } else { floor }
      assert_true(rounded.identical(make(expected, -shift, p)))
      assert_true(status.inexact())
      assert_false(
        status.overflow() ||
        status.underflow() ||
        status.not_computed() ||
        status.invalid_operation() ||
        status.division_by_zero(),
      )
    }
  }
}
