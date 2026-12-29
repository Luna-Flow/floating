///|
/// Subtract ceilings of table logs at just 64 fractional bits. This
/// leaves a lower bound on the residual. In particular D <= exp(R) < 2
/// and subtracting the full table floors cannot underflow.
fn binary_exp_digit(rest : UInt64, level : Int32) -> (Int32, UInt64) {
  let mut j = 0
  let mut used = 0UL
  for step = 4; step > 0; step = step >> 1 {
    let trial = j + step
    let cost = binary_ln_table_words[(level * 7 + trial) * 130 - 1] + 1UL
    if cost <= rest {
      j = trial
      used = cost
    }
  }
  (j, rest - used)
}

///|
/// Taper the block widths as the exponent of the outer factor grows.
/// For quadratic products the cost in full products is approximately
/// m + N/(3m). The exact choice affects speed only.
fn binary_series_block(terms : Int32) -> Int32 {
  let mut m = 1
  while 3 * m * (m + 1) < terms {
    m += 1
  }
  m
}

///|
/// With U = 2^f, store P_1,...,P_m, each in w = f/64 words.
/// For x = a/U < 1/16 the deficit from U x^j is below three units:
/// the high product loses less than two and the inherited error
/// is at most 3x. Full-width rows also zero-extend vanished powers.
fn binary_series_powers(
  a : Coeff,
  w : Int32,
  m : Int32,
  scratch : FixedArray[UInt64],
) -> FixedArray[UInt64] {
  let powers = FixedArray::make(w * m, 0UL)
  for i in 0..<w {
    powers.unsafe_set(i, bin_coeff_word(a, i))
  }
  if w < 24 {
    for j in 1..<m {
      bin_limbs_product(scratch, 0, powers, (j - 1) * w, w, powers, 0, w)
      FixedArray::unsafe_blit(powers, j * w, scratch, w, w)
    }
    return powers
  }
  let power = FixedArray::make(w, 0UL)
  FixedArray::unsafe_blit(power, 0, powers, 0, w)
  for j in 1..<m {
    ignore(binary_ln_table_product(power, power, w, powers, 0, w, scratch, w))
    FixedArray::unsafe_blit(powers, j * w, power, 0, w)
  }
  powers
}

///|
/// Rectangular splitting of exp(x), 0 < x = a/2^f < 2^-k, k >= 4.
/// Visit n = N-1,...,0, j = n mod m. Multiply the suffix by x^m at
/// block crossings, add x^j, then divide by max(n,1). This gives
/// sum_{i<N} x^i/i!. While the pending denominator d fits in 32 bits
/// we add d P_j and defer the division. The suffix and every sum before
/// division are bounded by exp(x) < 2, so one extra word suffices.
///
/// In block b use S_b = 2^f / B^(b h), B = 2^64, h = floor(km/64).
/// Every scale is positive with at least one word since k(N-1) < f
/// for N > 2 and k < f. The input suffix error at a block crossing
/// is multiplied by at most B^h x^m <= 1. Dropping the low b h words
/// of P_j costs less than one more unit at this scale, hence less than
/// four units per addition. At the crossing, P_m's error is multiplied
/// by a suffix below 2, and the high product loses less than two more.
/// Each pending division loses less than one. The omitted tail costs
/// at most one unit by rect_factorial_terms. Every error is downward.
fn binary_exp_tapered(a : Coeff, f : Int32, k : Int32) -> (Coeff, Int32) {
  let terms = rect_factorial_terms(k, f)
  let m = binary_series_block(terms)
  let w = f / 64
  let h = k * m / 64
  let scratch = FixedArray::make(2 * w + 1, 0UL)
  let powers = binary_series_powers(a, w, m, scratch)
  let acc = FixedArray::make(w + 1, 0UL)
  let mut d = 1UL
  let last = (terms - 1) / m
  for b = last; b >= 0; b = b - 1 {
    let drop = b * h
    let width = w - drop
    if b != last {
      let prev = width - h
      ignore(
        binary_ln_table_product(
          acc,
          acc,
          prev + 1,
          powers,
          (m - 1) * w + drop,
          width,
          scratch,
          prev,
        ),
      )
    }
    for j = Int32::min(terms - b * m, m) - 1; j >= 0; j = j - 1 {
      let n = b * m + j
      let divisor = Int32::max(1, n).to_uint64()
      if d * divisor > 0xffff_ffffUL {
        ignore(bin_coeff_words_div_small(acc, acc, width + 1, d))
        d = 1UL
      }
      let carry = if j == 0 {
        d
      } else {
        @binary_kernel.bin_limbs_addmul_1(
          acc,
          0,
          powers,
          (j - 1) * w + drop,
          width,
          d,
        )
      }
      acc.unsafe_set(width, acc.unsafe_get(width) + carry)
      d = d * divisor
    }
  }
  if d > 1UL {
    ignore(bin_coeff_words_div_small(acc, acc, w + 1, d))
  }
  (bin_coeff_from_words(acc, w + 1), 5 * terms + 10 * last + 1)
}

///|
/// Invert the reduction of binary_ln_unit_table_bounds. Let U = 2^f,
/// R = reduction.reduced/U, T the sum of table floors and x = R-T/U.
/// Then 0 <= ln D - T/U < 26/U. Hence D exp(x) overestimates exp(R)
/// by less than 104/U since D < 2, exp(x) < 2 and 1-exp(-t) <= t.
/// The final floor loses less than one unit.
fn binary_exp_dyadic_center(reduced : Coeff, f : Int32) -> (Coeff, Int32)? {
  let leading = bin_coeff_word(reduced, f / 64 - 1)
  let (a, after_first) = binary_exp_digit(leading, 0)
  let (b, after_second) = binary_exp_digit(after_first, 1)
  let (c, after_third) = binary_exp_digit(after_second, 2)
  let limit = if f < 512 { 9 } else if f < 1536 { 16 } else { 32 }
  let mut extra = 0
  let mut rest = after_third
  for k in 10..<=limit {
    let cost = binary_ln_table_words[(k + 12) * 130 - 1] + 1UL
    if cost <= rest {
      extra = extra | (1 << (k - 10))
      rest -= cost
    }
  }
  let logs = FixedArray::make(f / 64, 0UL)
  let (factor, shift) = binary_log_factor(logs, a + 8, b + 64, c + 512, extra)
  let t = bin_coeff_from_words(logs, f / 64)
  guard reduced.sub_checked(t) is Ok(x) else { return None }
  let k = f - x.bit_length()
  guard k >= 4 else { return None }
  let (sum, error) = if x.is_zero() {
    (Coeff::one().shift_left(f), 0)
  } else {
    binary_exp_tapered(x, f, k)
  }
  Some((sum.mul(factor).shift_right(shift), 2 * error + 1))
}

///|
fn binary_exp_dyadic_bounds(
  value : Binary,
  work_precision : Int32,
) -> (Binary, Binary)? {
  guard work_precision >= 192 && work_precision <= 8290 else { return None }
  let f = (work_precision + 30 + 63) / 64 * 64
  guard fixed_exp_reduce(value, f) is Some(reduction) &&
    binary_exp_dyadic_center(reduction.reduced, f) is Some((mid, upper)) else {
    return None
  }
  let low = mid.sub_checked(Coeff::from_uint64(104UL)).unwrap()
  let high = mid.add(Coeff::from_uint64(upper.to_uint64()))
  fixed_exp_finish(low, high, reduction, f, work_precision)
}
