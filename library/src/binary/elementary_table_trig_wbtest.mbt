///|
/// Compare to an independent fixed-point series, with all values
/// expressed in units of 2^-2368 before the final comparisons.
fn trig_prefix_assert_contains(
  actual : BurstBall,
  reference : BurstBall,
  f : Int32,
) -> Unit raise {
  let lo = actual.mid.sub_checked(actual.rad).unwrap().shift_left(2368 - f)
  let hi = actual.mid.add(actual.rad).shift_left(2368 - f)
  assert_true(
    lo.compare(reference.mid.sub_checked(reference.rad).unwrap()) <= 0,
  )
  assert_true(hi.compare(reference.mid.add(reference.rad)) >= 0)
  assert_true(actual.rad.compare(Coeff::from_uint64(50UL)) <= 0)
}

///|
// oracle: B, S
// source: B: independent fixed-point series at 2368 bits, including x = 1. Both ends must yield the same floor. S: check every row and whole-word and partial-word windows.
// shares: Coeff construction, addition, subtraction, shifting, comparison. No reference lookup or split tree.
// primitives: burst_trig_fixed_stage computes fixed-point series bounds without the table.
test "prefix digits agree with the fixed-point series in every row" {
  let stride = binary_trig_round_digit_bits
  assert_eq(stride, 6)
  let base = 1 << stride
  let levels = 24 / stride
  assert_eq(binary_trig_table_words.length(), (levels + 1) * base * 35)
  let mut row = 0
  for level in 0..<levels {
    let digits = if level == 0 { base } else { base / 2 }
    for j in 1..<=digits {
      // fixed_series_run accepts multiplier = 2^s. At x = 1 the first
      // term is exact and subsequent terms still decrease.
      let reference = burst_trig_fixed_stage(
        Coeff::from_uint64(j.to_uint64()),
        (level + 1) * stride,
        2368,
        burst_trig_no_mutation,
      ).unwrap()
      for ball in [reference.cos, reference.sin] {
        let lower = ball.mid.sub_checked(ball.rad).unwrap()
        let upper = ball.mid.add(ball.rad)
        for f in [1584, 1600, 1601, 2048, 2160, 2175, 2176, 2177, 2239, 2240] {
          let got = binary_trig_table_floor(row, f)
          assert_eq(got.compare(lower.shift_right(2368 - f)), 0)
          assert_eq(got.compare(upper.shift_right(2368 - f)), 0)
        }
        row += 1
      }
    }
  }
  assert_eq(row * 35, binary_trig_table_words.length())
}

///|
// oracle: B, S
// source: B: direct fixed-point evaluation of the full angle across signed carries, zero digits and ties. S: each fold at most doubles the radius and adds six. With four digits the radius is at most 50, starting at one. Out-of-window and mutated calls must decline.
// shares: Coeff arithmetic, the BurstBall container, comparisons and shifts. The reference does not split digits or compose rotations.
// primitives: burst_trig_fixed_stage encloses the unsplit argument. trig_prefix_assert_contains compares both endpoints.
test "prefix rotations cover full angles and decline outside their window" {
  let clean = burst_trig_no_mutation
  let stride = binary_trig_round_digit_bits
  let cases : Array[Int32] = [
    1, 15, 16, 17, 63, 64, 65, 255, 256, 257, 4095, 4096, 4097, 0x600001, 0x7fffff,
    0x800000, 0x800001, 0xaaaaaa, 0x555555, 0xffffff,
  ]
  // At each cut exercise both sides of the first and last rounding
  // boundaries. The top cut includes P_1 = B followed by -B/2.
  for level in 1..<(24 / stride) {
    let half_step = 1 << (23 - level * stride)
    for delta in [-1, 0, 1] {
      cases.push(half_step + delta)
      cases.push(0x1000000 - half_step + delta)
    }
  }
  for n in cases {
    let input = Coeff::from_uint64(n.to_uint64())
    let reference = burst_trig_fixed_stage(input, 24, 2368, clean).unwrap()
    for f in [1584, 2163, 2240] {
      let actual = burst_trig_prefix(input, f, clean).unwrap()
      trig_prefix_assert_contains(actual.sin, reference.sin, f)
      trig_prefix_assert_contains(actual.cos, reference.cos, f)
    }
  }
  assert_true(burst_trig_prefix(Coeff::zero(), 2163, clean) is None)
  assert_true(
    burst_trig_prefix(Coeff::one().shift_left(24), 2163, clean) is None,
  )
  assert_true(burst_trig_prefix(Coeff::one(), 1583, clean) is None)
  assert_true(burst_trig_prefix(Coeff::one(), 2241, clean) is None)
  let large = Coeff::one().shift_left(64)
  assert_true(burst_trig_prefix(large, 2163, clean) is None)
  let mutations : Array[BurstTrigMutation] = [
    { ..clean, mid_bias_bits: 1, },
    { ..clean, split_reduce_terms: 1, },
    { ..clean, pi_drop_bits: 1, },
    { ..clean, cos_swap_ends: true, },
    { ..clean, cos_no_plus_one: true, },
  ]
  for mutation in mutations {
    assert_true(burst_trig_prefix(Coeff::one(), 2163, mutation) is None)
  }
}

///|
// oracle: A, S
// source: A: enclosure_rows_wbtest.mbt from tools/generate_enclosure_rows.py, GNU MPFR 4.2.2 sin and cos directed outwards at 2352 bits, library-ran: no. Both endpoints round identically at the requested precision and exclude the result, so only inexact is expected. S: the last table scale and the next scale must both certify in one attempt.
// shares: burst_trig_test_corpus supplies four dyadic arguments. Binary::to_hex, from_hex_ctx and add_ctx identify and read the MPFR rows. with_precision_raw rounds both reference ends, without the trigonometric kernel or its Ziv loop. fixed_trig_reduce checks the selected scale.
// primitives: burst_trig_test_reference retrieves the stored MPFR endpoints. assert_identical compares sign, class, precision and value.
test "signed prefix and its fallback round both signs in one attempt" {
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let mut checked = 0
  for x in burst_trig_test_corpus() {
    let top = binary_top_bound(x)
    if x.precision() != 2000 || (top != -1L && top != 0L) {
      continue
    }
    // |x| in [1/4,1/2) or [1/2,1). Reduction gives lz = 3 or 2.
    // Initial work is p + 96. The last covered f is 2240.
    let last = 2094 + top.to_int()
    for cosine in [false, true] {
      let reference = burst_trig_test_reference(x, cosine, 2064).unwrap()
      for precision in [2048, last, last + 1] {
        let work = precision + 96
        let reduced = fixed_trig_reduce(x, cosine, work + 48).unwrap()
        assert_eq(reduced.f, 2240 + precision - last)
        let first = reduced.fraction.shift_right(reduced.f - 24)
        assert_false(first.is_zero())
        let stage = burst_trig_prefix(first, reduced.f, burst_trig_no_mutation)
        assert_eq(stage is Some(_), precision <= last)
        let bounds = binary_trig_bounds_burst(x, cosine, work).unwrap()
        assert_true(burst_test_contains(bounds, reference))
        for rounding in modes {
          let context = BinaryContext::new(precision~, rounding~).with_refinement_limit(
            Some(1),
          )
          let expected = reference.0.with_precision_raw(precision, rounding)
          assert_identical(
            reference.1.with_precision_raw(precision, rounding),
            expected,
          )
          assert_true(
            expected.compare(reference.0) < 0 ||
            expected.compare(reference.1) > 0,
          )
          let result = if cosine {
            x.try_cos_ctx(context).unwrap()
          } else {
            x.try_sin_ctx(context).unwrap()
          }
          assert_identical(result.0, expected)
          assert_true(result.1 == BinaryFlags::from_bits(binary_flag_inexact))
          checked += 1
        }
      }
    }
  }
  assert_eq(checked, 120)
}
