///|
/// Enclosure of `ln(value)` for `1 < value <= 2` that is exact at the working
/// precision, by the series `ln v = 2 * sum z^(2k+1) / (2k+1)` with
/// `z = (v - 1) / (v + 1) <= 1/3`, in fixed point; `None` when the argument is
/// not exact, not in range, or so close to 1 that the general path is cheaper.
///
/// Everything is measured in units of `2^-F` with `F = work + 16 + lz`, where
/// `2^-lz` is about `z`, so the result keeps `work + 16` significant bits even
/// when `z` is small. The computed quantities are `Z = floor(z 2^F)`,
/// `Q = floor(Z^2 / 2^F)`, `P(0) = Z`, `P(k) = floor(P(k-1) Q / 2^F)` and the
/// terms `T(k) = floor(P(k) / (2k + 1))`. Every one is at most its exact
/// counterpart (all are nonnegative, every operation rounds down and `Z <=
/// z 2^F`), so `sum T` is a lower bound. For the error `d(k)` of `P(k)`,
/// `Q >= Z^2 / 2^F - 1 > z^2 2^F - 2 z - 1 >= z^2 2^F - 5/3`, so
/// `d(k) <= d(k-1) / 9 + (5/3) / 3 + 1 < d(k-1) / 9 + 1.56`, `d(0) < 1`, hence
/// `d(k) < 2`. The first term is short by less than one, each subsequent
/// term by less than `2 / (2k + 1) + 1 < 2`. When `P(n) < 2^6` the omitted
/// exact terms in these units sum to at most
/// `(P(n) + 2) / ((2n + 1) (1 - z^2))`. Since `n >= 1` and `1 - z^2 >= 8/9`,
/// `sum T + 2n + 2^6 + 6` bounds the sum from above.
fn binary_ln_unit_fixed_bounds(
  value : Binary,
  work_precision : Int32,
) -> (Binary, Binary)? {
  guard value.classify() == FpClass::Finite &&
    !value.is_zero() &&
    !value.is_sign_minus() else {
    return None
  }
  let rounded = value.with_precision_raw(
    work_precision,
    BinaryRoundingMode::RoundTowardNegative,
  )
  guard rounded.compare(value) == 0 else { return None }
  let one = Binary::one_raw(precision=work_precision)
  guard value.compare(one) > 0 &&
    value.compare(Binary::from_int_raw(2, precision=work_precision)) <= 0 else {
    return None
  }
  let coefficient = value.coefficient_()
  let exponent = value.exponent2()
  let (scaled_value, unit_shift) = if exponent >= 0 {
    (coefficient.shift_left(exponent), 0)
  } else {
    (coefficient, -exponent)
  }
  let unit = Coeff::one().shift_left(unit_shift)
  let numerator = scaled_value.sub_checked(unit).unwrap()
  let denominator = scaled_value.add(unit)
  binary_ln_ratio_fixed_bounds(numerator, denominator, work_precision)
}

///|
/// Both callers supply a positive exact ratio at most 1/3. The same
/// power error and tail bound apply to log1p without adding one to x.
fn binary_ln_ratio_fixed_bounds(
  numerator : Coeff,
  denominator : Coeff,
  work_precision : Int32,
) -> (Binary, Binary)? {
  // z = numerator / denominator lies in (0, 1/3] and 2^-lz <= 2z.
  let lz = denominator.bit_length() - numerator.bit_length() + 1
  guard lz <= 4 * work_precision + 64 else { return None }
  let fractional = work_precision + 16 + lz
  let z = numerator.shift_left(fractional).div_rem_checked(denominator).unwrap().0
  let square = z.mul(z).shift_right(fractional)
  guard binary_ln_artanh_loop(z, square, fractional) is Some((sum, index)) else {
    return None
  }
  let slack = Coeff::from_uint64((2 * index + 70).to_uint64())
  let lower = Binary::make_coeff(
    sum.shift_left(1),
    -fractional,
    work_precision,
    mode=BinaryRoundingMode::RoundTowardNegative,
  )
  let upper = Binary::make_coeff(
    sum.add(slack).shift_left(1),
    -fractional,
    work_precision,
    mode=BinaryRoundingMode::RoundTowardPositive,
  )
  Some((lower, upper))
}

///|
/// For a nonzero dyadic x = +/- c * 2^e in [-1/2,1/2],
/// abs(log1p(x)) = 2 atanh(c / (2^(1-e) +/- c)). Form this
/// ratio exactly even when 1 + x would round to one. Restrict the
/// shift before allocating. A much smaller x keeps the scalar fallback.
fn binary_log1p_fixed_bounds(
  point : Binary,
  work_precision : Int32,
) -> (Binary, Binary)? {
  let e = point.exponent2()
  guard !point.is_zero() && e < 0 && e >= -2 * work_precision - 64 else {
    return None
  }
  let c = point.coefficient_()
  let two = Coeff::one().shift_left(1 - e)
  if point.is_sign_minus() {
    let d = two.sub_checked(c).unwrap()
    guard binary_ln_ratio_fixed_bounds(c, d, work_precision) is Some((lo, hi)) else {
      return None
    }
    Some((hi.neg(), lo.neg()))
  } else {
    binary_ln_ratio_fixed_bounds(c, two.add(c), work_precision)
  }
}
