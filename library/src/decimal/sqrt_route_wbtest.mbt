///|
// Differential test of `sqrt_ctx` against the previous route (the exact attempt
// without the residue filter, and the tie decision by squaring the midpoint),
// kept below as reference code, and values written out by CPython `decimal`.

fn reference_sqrt_fixed_result(
  operand : Decimal,
  ctx : DecimalContext,
  precision : Int32,
) -> (Decimal, DecimalFlags) {
  let adjusted = adjusted_exponent(operand)
  let root_adjusted = adjusted >> 1
  // Round directly at the representable subnormal precision.  Rounding first
  // at the nominal context precision and then again in normalization can
  // double-round a tiny square root (for example 1.2E-19 at p=2).
  let root_exponent = Int32::max(etiny(ctx), root_adjusted - precision + 1)
  let scale = operand.exponent10() - root_exponent * 2
  let (quotient0, inexact, midpoint_cmp) = if scale >= 0 {
    let radicand = dec_coeff_shift_power10_repr(
      operand.coefficient_repr(),
      scale,
    )
    let (root, remainder) = dec_coeff_integer_sqrt_rem_repr(radicand)
    let inexact = !remainder.is_zero()
    let midpoint = dec_coeff_magnitude_add_unit(
      dec_coeff_multiply_by_unit_repr(root, 2),
      1,
    )
    (
      root,
      inexact,
      if inexact {
        dec_coeff_compare_repr(
          dec_coeff_multiply_by_unit_repr(radicand, 4),
          dec_coeff_square_repr(midpoint),
        )
      } else {
        0
      },
    )
  } else {
    let denominator_digits = -scale
    let odd_scale = denominator_digits % 2 == 1
    let normalized_radicand = if odd_scale {
      dec_coeff_multiply_by_unit_repr(operand.coefficient_repr(), 10)
    } else {
      operand.coefficient_repr()
    }
    let (root, root_remainder) = dec_coeff_integer_sqrt_rem_repr(
      normalized_radicand,
    )
    let parity_adjustment = if odd_scale { 1 } else { 0 }
    let root_divisor = dec_coeff_power10_repr(
      (denominator_digits + parity_adjustment) / 2,
    )
    let (quotient, discarded) = dec_coeff_div_rem_repr(root, root_divisor)
    let denominator = dec_coeff_power10_repr(denominator_digits)
    let inexact = !root_remainder.is_zero() || !discarded.is_zero()
    let midpoint = dec_coeff_magnitude_add_unit(
      dec_coeff_multiply_by_unit_repr(quotient, 2),
      1,
    )
    (
      quotient,
      inexact,
      if inexact {
        dec_coeff_compare_repr(
          dec_coeff_multiply_by_unit_repr(operand.coefficient_repr(), 4),
          dec_coeff_multiply_repr(dec_coeff_square_repr(midpoint), denominator),
        )
      } else {
        0
      },
    )
  }
  let quotient = if decimal_sqrt_should_increment(
      quotient0,
      midpoint_cmp,
      inexact,
      ctx.decimal_rounding,
    ) {
    dec_coeff_magnitude_add_unit(quotient0, 1)
  } else {
    quotient0
  }
  let (quotient, result_exponent) = if quotient.digits10() > precision {
    match exact_divide_by_power_of_ten_repr(quotient, 1) {
      Some(value) => (value, root_exponent + 1)
      None => abort("decimal sqrt carry normalization was not exact")
    }
  } else {
    (quotient, root_exponent)
  }
  let (value, normalized_flags) = normalize_decimal_parts_ctx_repr(
    false, quotient, result_exponent, ctx,
  )
  let flags = {
    ..normalized_flags,
    inexact: normalized_flags.inexact || inexact,
  }
  // An inexact root below 10^e_min is tiny, detected before rounding (IEEE
  // 754-2019 7.5: for decimal formats tininess is detected before rounding).
  let tiny = inexact && root_adjusted < ctx.e_min
  let flags = if tiny {
    { ..flags, underflow: true, }
  } else {
    with_underflow_for_inexact_subnormal(value, flags, ctx)
  }
  (value, flags)
}

///|
fn reference_exact_finite_sqrt(value : Decimal, precision : Int32) -> Decimal? {
  guard value.is_finite() else { return None }
  if value.coefficient_repr().is_zero() {
    let preferred_exponent = value.exponent10() >> 1
    return Some(
      finite_with_exponent_repr(
        value.is_sign_minus(),
        dec_coeff_zero(),
        preferred_exponent,
        precision,
      ),
    )
  }
  guard !value.is_sign_minus() else { return None }
  let (normalized_coeff0, normalized_exp) = remove_factor10_repr(
    value.coefficient_repr(),
    value.exponent10(),
  )
  let (radicand, exponent10) = if (normalized_exp & 1) == 0 {
    (normalized_coeff0, normalized_exp)
  } else {
    (dec_coeff_multiply_by_unit_repr(normalized_coeff0, 10), normalized_exp - 1)
  }
  // The floor root and its remainder radicand - root^2 come from one Newton
  // iteration: the radicand is a square exactly when the remainder is zero, so
  // the root is not squared again.
  let (root, remainder) = dec_coeff_integer_sqrt_rem_repr(radicand)
  if remainder.is_zero() {
    let exact = finite_with_exponent_repr(
      false,
      root,
      exponent10 / 2,
      precision,
    )
    let preferred_exponent = value.exponent10() >> 1
    let extra_zeros = exact.exponent10() - preferred_exponent
    let available_zeros = Int32::max(
      0,
      precision - exact.coefficient_repr().digits10(),
    )
    let zeros_to_add = Int32::min(extra_zeros, available_zeros)
    if zeros_to_add > 0 {
      Some(
        finite_with_exponent_repr(
          false,
          dec_coeff_shift_power10_repr(exact.coefficient_repr(), zeros_to_add),
          exact.exponent10() - zeros_to_add,
          precision,
        ),
      )
    } else {
      Some(exact)
    }
  } else {
    None
  }
}

///|
fn Decimal::reference_sqrt_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      if self.is_sign_minus() {
        (Decimal::nan(precision~), invalid_flags())
      } else {
        (Decimal::inf(precision~), DecimalFlags::new())
      }
    FpClass::Finite =>
      if self.is_sign_minus() && !self.coefficient_repr().is_zero() {
        (Decimal::nan(precision~), invalid_flags())
      } else if decimal_sqrt_tiny_result(self, ctx) is Some(tiny) {
        tiny
      } else {
        match reference_exact_finite_sqrt(self, precision) {
          Some(root) =>
            if root.coefficient_repr().is_zero() {
              finalize_finite_ctx(root, DecimalFlags::new(), ctx)
            } else {
              normalize_decimal_parts_ctx_repr(
                root.is_sign_minus(),
                root.coefficient_repr(),
                root.exponent10(),
                ctx,
              )
            }
          None => reference_sqrt_fixed_result(self, ctx, precision)
        }
      }
  }
}

///|
fn sqrt_route_same(
  a : (Decimal, DecimalFlags),
  b : (Decimal, DecimalFlags),
) -> Bool {
  a.0.identical(b.0) && a.1 == b.1
}

///|
fn sqrt_route_modes() -> Array[DecimalRoundingMode] {
  [
    DecimalRoundingMode::RoundTiesToEven,
    DecimalRoundingMode::RoundTiesToAway,
    DecimalRoundingMode::RoundTowardZero,
    DecimalRoundingMode::RoundTowardPositive,
    DecimalRoundingMode::RoundTowardNegative,
  ]
}

///|
fn sqrt_route_digits(count : Int32, salt : Int32) -> String {
  let out = StringBuilder()
  let mut state = (salt * 7919 + 13).reinterpret_as_uint()
  for index in 0..<count {
    state = state * 1664525U + 1013904223U
    let draw = ((state >> 24) % 9U).reinterpret_as_int()
    let digit = if index == 0 {
      1 + ((state >> 16) % 9U).reinterpret_as_int()
    } else if draw == 0 {
      0
    } else if draw == 1 {
      9
    } else {
      ((state >> 16) % 10U).reinterpret_as_int()
    }
    out.write_char(Int32::unsafe_to_char(48 + digit))
  }
  out.to_string()
}

///|
fn sqrt_route_value(text : String) -> Decimal {
  Decimal::from_string(text, precision=Int32::max(34, text.length())).unwrap()
}

///|
// oracle: A
// source: CPython `decimal` for ties-to-even (its sqrt always rounds half even), exact Python integer arithmetic (math.isqrt and Fraction midpoint comparison, script in the PR body) for the other four modes, values and Inexact flag written out; operands are squares, squares +-1, n^2 + n and n^2 + n + 1 (the two sides of the tie test), random and special values
// shares: nothing
test "sqrt_ctx matches CPython decimal on squares, near squares and random operands" {
  let modes = {
    "RoundTiesToEven": DecimalRoundingMode::RoundTiesToEven,
    "RoundTiesToAway": DecimalRoundingMode::RoundTiesToAway,
    "RoundTowardZero": DecimalRoundingMode::RoundTowardZero,
    "RoundTowardPositive": DecimalRoundingMode::RoundTowardPositive,
    "RoundTowardNegative": DecimalRoundingMode::RoundTowardNegative,
  }
  let cases : Array[(String, Int32, String, String, Bool)] = [
    ("1E0", 50, "RoundTiesToEven", "1", false),
    ("1E0", 50, "RoundTowardNegative", "1", false),
    ("1E0", 50, "RoundTowardZero", "1", false),
    ("1E0", 3, "RoundTiesToEven", "1", false),
    ("1E0", 3, "RoundTowardZero", "1", false),
    ("1E0", 3, "RoundTiesToAway", "1", false),
    ("1E0", 2, "RoundTowardZero", "1", false),
    ("1E0", 2, "RoundTiesToEven", "1", false),
    ("1E0", 2, "RoundTowardNegative", "1", false),
    ("2E0", 3, "RoundTowardPositive", "1.42", true),
    ("2E0", 3, "RoundTowardZero", "1.41", true),
    ("2E0", 3, "RoundTowardNegative", "1.41", true),
    (
      "2E0", 34, "RoundTowardPositive", "1.414213562373095048801688724209699", true,
    ),
    ("2E0", 34, "RoundTiesToAway", "1.414213562373095048801688724209698", true),
    (
      "2E0", 34, "RoundTowardNegative", "1.414213562373095048801688724209698", true,
    ),
    ("2E0", 16, "RoundTiesToAway", "1.414213562373095", true),
    ("2E0", 16, "RoundTowardNegative", "1.414213562373095", true),
    ("2E0", 16, "RoundTiesToEven", "1.414213562373095", true),
    ("3E0", 2, "RoundTowardPositive", "1.8", true),
    ("3E0", 2, "RoundTowardNegative", "1.7", true),
    ("3E0", 2, "RoundTiesToAway", "1.7", true),
    (
      "3E0", 50, "RoundTowardPositive", "1.7320508075688772935274463415058723669428052538104",
      true,
    ),
    (
      "3E0", 50, "RoundTiesToAway", "1.7320508075688772935274463415058723669428052538104",
      true,
    ),
    (
      "3E0", 50, "RoundTowardZero", "1.7320508075688772935274463415058723669428052538103",
      true,
    ),
    ("3E0", 9, "RoundTowardZero", "1.73205080", true),
    ("3E0", 9, "RoundTiesToAway", "1.73205081", true),
    ("3E0", 9, "RoundTowardPositive", "1.73205081", true),
    ("3E0", 34, "RoundTowardZero", "1.732050807568877293527446341505872", true),
    ("3E0", 34, "RoundTiesToEven", "1.732050807568877293527446341505872", true),
    (
      "3E0", 34, "RoundTowardPositive", "1.732050807568877293527446341505873", true,
    ),
    ("3E0", 9, "RoundTowardZero", "1.73205080", true),
    ("3E0", 9, "RoundTiesToAway", "1.73205081", true),
    ("3E0", 9, "RoundTiesToEven", "1.73205081", true),
    (
      "3E0", 50, "RoundTiesToEven", "1.7320508075688772935274463415058723669428052538104",
      true,
    ),
    (
      "3E0", 50, "RoundTiesToAway", "1.7320508075688772935274463415058723669428052538104",
      true,
    ),
    (
      "3E0", 50, "RoundTowardPositive", "1.7320508075688772935274463415058723669428052538104",
      true,
    ),
    ("1E1", 3, "RoundTowardZero", "3.16", true),
    ("1E1", 3, "RoundTowardNegative", "3.16", true),
    ("1E1", 3, "RoundTiesToEven", "3.16", true),
    ("1E1", 2, "RoundTowardPositive", "3.2", true),
    ("1E1", 2, "RoundTiesToEven", "3.2", true),
    ("1E1", 2, "RoundTowardNegative", "3.1", true),
    ("1E1", 5, "RoundTowardNegative", "3.1622", true),
    ("1E1", 5, "RoundTowardZero", "3.1622", true),
    ("1E1", 5, "RoundTiesToEven", "3.1623", true),
    (
      "2E1", 50, "RoundTiesToEven", "4.4721359549995793928183473374625524708812367192231",
      true,
    ),
    (
      "2E1", 50, "RoundTowardNegative", "4.4721359549995793928183473374625524708812367192230",
      true,
    ),
    (
      "2E1", 50, "RoundTowardPositive", "4.4721359549995793928183473374625524708812367192231",
      true,
    ),
    ("2E1", 19, "RoundTiesToEven", "4.472135954999579393", true),
    ("2E1", 19, "RoundTowardNegative", "4.472135954999579392", true),
    ("2E1", 19, "RoundTowardPositive", "4.472135954999579393", true),
    ("2E1", 7, "RoundTowardZero", "4.472135", true),
    ("2E1", 7, "RoundTiesToAway", "4.472136", true),
    ("2E1", 7, "RoundTiesToEven", "4.472136", true),
    ("3E1", 9, "RoundTowardNegative", "5.47722557", true),
    ("3E1", 9, "RoundTowardPositive", "5.47722558", true),
    ("3E1", 9, "RoundTowardZero", "5.47722557", true),
    ("3E1", 5, "RoundTiesToEven", "5.4772", true),
    ("3E1", 5, "RoundTowardZero", "5.4772", true),
    ("3E1", 5, "RoundTiesToAway", "5.4772", true),
    ("3E1", 7, "RoundTiesToAway", "5.477226", true),
    ("3E1", 7, "RoundTowardNegative", "5.477225", true),
    ("3E1", 7, "RoundTowardPositive", "5.477226", true),
    ("3E1", 7, "RoundTowardNegative", "5.477225", true),
    ("3E1", 7, "RoundTowardZero", "5.477225", true),
    ("3E1", 7, "RoundTiesToEven", "5.477226", true),
    ("3E1", 3, "RoundTiesToEven", "5.48", true),
    ("3E1", 3, "RoundTiesToAway", "5.48", true),
    ("3E1", 3, "RoundTowardNegative", "5.47", true),
    ("3E1", 5, "RoundTiesToAway", "5.4772", true),
    ("3E1", 5, "RoundTowardPositive", "5.4773", true),
    ("3E1", 5, "RoundTowardNegative", "5.4772", true),
    ("1E2", 7, "RoundTowardNegative", "1E+1", false),
    ("1E2", 7, "RoundTowardPositive", "1E+1", false),
    ("1E2", 7, "RoundTiesToAway", "1E+1", false),
    ("1E2", 1, "RoundTowardNegative", "1E+1", false),
    ("1E2", 1, "RoundTowardZero", "1E+1", false),
    ("1E2", 1, "RoundTowardPositive", "1E+1", false),
    ("1E2", 19, "RoundTowardPositive", "1E+1", false),
    ("1E2", 19, "RoundTowardNegative", "1E+1", false),
    ("1E2", 19, "RoundTiesToAway", "1E+1", false),
    (
      "2E2", 34, "RoundTowardPositive", "14.14213562373095048801688724209699", true,
    ),
    (
      "2E2", 34, "RoundTowardNegative", "14.14213562373095048801688724209698", true,
    ),
    ("2E2", 34, "RoundTiesToAway", "14.14213562373095048801688724209698", true),
    (
      "2E2", 50, "RoundTowardPositive", "14.142135623730950488016887242096980785696718753770",
      true,
    ),
    (
      "2E2", 50, "RoundTowardZero", "14.142135623730950488016887242096980785696718753769",
      true,
    ),
    (
      "2E2", 50, "RoundTiesToEven", "14.142135623730950488016887242096980785696718753769",
      true,
    ),
    ("2E2", 1, "RoundTiesToEven", "1E+1", true),
    ("2E2", 1, "RoundTowardPositive", "2E+1", true),
    ("2E2", 1, "RoundTowardNegative", "1E+1", true),
    (
      "9999999999999997900254631487641E40", 19, "RoundTiesToEven", "3.162277660168379E+35",
      false,
    ),
    ("99E1", 7, "RoundTowardNegative", "31.46426", true),
    ("90E1", 34, "RoundTiesToAway", "30", false),
    ("6E40", 5, "RoundTowardNegative", "2.4494E+20", true),
    ("8E3", 16, "RoundTiesToEven", "89.44271909999159", true),
    (
      "7366819990862303813762273760267481950737E-30", 34, "RoundTiesToAway", "85830.18111866188887380786188233458",
      true,
    ),
    ("48E2", 5, "RoundTowardZero", "69.282", true),
    (
      "15241578753238836750560890354538942246703E1", 5, "RoundTowardPositive", "3.9041E+20",
      true,
    ),
    ("13E1", 34, "RoundTowardZero", "11.40175425099137979136049025566754", true),
    (
      "380659199192026344556587842803338203826622307044887207161533318635223105658039578997211430322089702749725710628906E4",
      50, "RoundTowardZero", "6.1697584976401332766987405851127882491029357025106E+58",
      true,
    ),
    (
      "10100E2", 50, "RoundTowardNegative", "1004.9875621120890270219264912759576186945023470026",
      true,
    ),
    ("4E3", 19, "RoundTiesToAway", "63.24555320336758664", true),
    ("49E1", 3, "RoundTowardNegative", "22.1", true),
    ("1887597580213081E-1", 2, "RoundTiesToAway", "1.4E+7", true),
    ("91E40", 9, "RoundTowardPositive", "9.53939202E+20", true),
    ("12E3", 19, "RoundTowardZero", "109.5445115010332226", true),
    ("999000E1", 7, "RoundTowardPositive", "3160.697", true),
    ("49E2", 3, "RoundTowardZero", "7E+1", false),
    ("0.01", 5, "RoundTiesToEven", "0.1", false),
    ("12E-1", 19, "RoundTowardNegative", "1.095445115010332226", true),
    ("8E1", 5, "RoundTowardZero", "8.9442", true),
    ("91E2", 5, "RoundTowardNegative", "95.393", true),
    ("10100E3", 2, "RoundTowardNegative", "3.1E+3", true),
    ("13E2", 2, "RoundTowardPositive", "37", true),
    ("80E1", 1, "RoundTiesToEven", "3E+1", true),
    ("3E40", 16, "RoundTiesToEven", "1.732050807568877E+20", true),
    (
      "9999E-2", 50, "RoundTiesToEven", "9.9994999874993749609347654199057604094367888213731",
      true,
    ),
    ("4E40", 3, "RoundTiesToEven", "2E+20", false),
    ("1000000", 34, "RoundTowardNegative", "1000", false),
    ("80E3", 34, "RoundTiesToAway", "282.8427124746190097603377448419396", true),
    ("152411370E-7", 19, "RoundTowardPositive", "3.903989882159020146", true),
    ("80E40", 5, "RoundTiesToAway", "8.9443E+20", true),
    ("110E0", 16, "RoundTowardPositive", "10.48808848170152", true),
    (
      "8334866953543484002137827088058861968194435369768369001404352296314512E7",
      2, "RoundTiesToAway", "2.9E+38", true,
    ),
    ("90E1", 3, "RoundTowardZero", "30", false),
    (
      "10000000000000001062532291656021E2", 50, "RoundTowardZero", "31622776601683795.000000000000001185854122563142186",
      true,
    ),
    ("9901E1", 5, "RoundTowardNegative", "314.65", true),
    ("48E3", 16, "RoundTiesToAway", "219.0890230020664", true),
    (
      "9900E-2", 34, "RoundTowardNegative", "9.949874371066199547344798210012060",
      true,
    ),
    (
      "15241578753238836750437433565526596567801E-2", 1, "RoundTowardZero", "1E+19",
      true,
    ),
    ("57E-2", 7, "RoundTowardPositive", "0.7549835", true),
    ("3", 1, "RoundTiesToAway", "2", true),
    ("8E2", 16, "RoundTowardZero", "28.28427124746190", true),
    ("9E2", 16, "RoundTowardZero", "3E+1", false),
    ("10100E0", 16, "RoundTowardNegative", "100.4987562112089", true),
    (
      "8212503130853487433246459747463122902063835507563033243580983740334328206111868945819521308741441476E4",
      9, "RoundTowardZero", "9.06228620E+51", true,
    ),
    ("9372219298090996076E-30", 3, "RoundTowardNegative", "0.00000306", true),
    ("12E4", 3, "RoundTiesToAway", "346", true),
    (
      "9999999999999997900254631487640E-2", 50, "RoundTowardPositive", "316227766016837.89999999999999998418861169915810169",
      true,
    ),
    (
      "794632655745978190225429678842854430975246930878899957663E-1", 16, "RoundTiesToAway",
      "8.914217047761279E+27", true,
    ),
    (
      "88603855985412572307161531121547414818665616E-1", 34, "RoundTowardNegative",
      "2976639984704441416624.455885609522", true,
    ),
    (
      "15241578753238836750437433565526596567800E0", 3, "RoundTowardZero", "1.23E+20",
      true,
    ),
    (
      "10000000000000001062532291656021E0", 7, "RoundTiesToEven", "3.162278E+15",
      true,
    ),
    ("998001E-2", 50, "RoundTowardPositive", "99.9", false),
    ("9900E1", 7, "RoundTowardPositive", "314.6427", true),
    ("998001E2", 7, "RoundTowardZero", "9.99E+3", false),
    ("49E0", 3, "RoundTiesToAway", "7", false),
    (
      "9999999999999997900254631487640E0", 3, "RoundTowardPositive", "3.17E+15",
      true,
    ),
    ("688989241527580537E-5", 7, "RoundTiesToEven", "2624860", true),
    (
      "8212503130853487433246459747463122902063835507563123866443059783195496417412748051054197139435436051E-1",
      19, "RoundTiesToEven", "2.865746522435905781E+49", true,
    ),
    (
      "9999999999999999900000000000000001E-2", 2, "RoundTowardNegative", "9.9E+15",
      true,
    ),
    (
      "131786741632143466004391971173E4", 1, "RoundTowardNegative", "3E+16", true,
    ),
    (
      "152399025E-7", 50, "RoundTowardNegative", "3.9038317714778642853526340806021910298767908194969",
      true,
    ),
    (
      "9E-7", 34, "RoundTowardZero", "0.0009486832980505137995996680633298155", true,
    ),
    ("90E1", 2, "RoundTiesToAway", "30", false),
    ("8E200", 1, "RoundTowardNegative", "2E+100", true),
    ("100E-7", 9, "RoundTowardZero", "0.00316227766", true),
    (
      "9999999999999999900000000000000000E-2", 19, "RoundTowardZero", "9999999999999999.949",
      true,
    ),
    ("100E2", 9, "RoundTowardPositive", "1.0E+2", false),
    (
      "8212503130853487433246459747463122902063835507563033243580983740334328206111868945819521308741441476E0",
      34, "RoundTowardNegative", "9.062286207604286116821130087910523E+49", true,
    ),
    ("12E0", 3, "RoundTowardNegative", "3.46", true),
    ("6E3", 5, "RoundTiesToAway", "77.460", true),
    ("9E40", 7, "RoundTowardNegative", "3E+20", false),
    ("4E+100", 2, "RoundTowardZero", "2E+50", false),
    (
      "9999999999999997900254631487640E-2", 34, "RoundTowardZero", "316227766016837.8999999999999999841",
      true,
    ),
    (
      "9999999999999999800000000000000000E2", 1, "RoundTowardPositive", "1E+18",
      true,
    ),
    (
      "9999999999999999800000000000000001E-7", 1, "RoundTiesToAway", "3E+13", true,
    ),
    (
      "8212503130853487433246459747463122902063835507563123866443059783195496417412748051054197139435436050E4",
      16, "RoundTiesToAway", "9.062286207604286E+51", true,
    ),
    (
      "88603855985412572307161531121547414818665616E4", 7, "RoundTowardNegative",
      "9.412962E+23", true,
    ),
    ("9E3", 3, "RoundTowardZero", "94.8", true),
    (
      "48E2", 34, "RoundTowardNegative", "69.28203230275509174109785366023489", true,
    ),
    ("152399024E0", 16, "RoundTowardNegative", "12344.99995949777", true),
    (
      "22747563994361000195523620538213242176963878201624895046040220590177812E-1",
      34, "RoundTowardZero", "4.769440637471128038730389476208853E+34", true,
    ),
    (
      "12E-2", 34, "RoundTowardNegative", "0.3464101615137754587054892683011744",
      true,
    ),
    ("12E2", 2, "RoundTiesToAway", "35", true),
    (
      "9999999999999997900254631487640E2", 3, "RoundTowardNegative", "3.16E+16",
      true,
    ),
    (
      "131786741632143466004391971173E-1", 1, "RoundTowardNegative", "1E+14", true,
    ),
    (
      "152411370E3", 50, "RoundTiesToAway", "390398.98821590201452236643621266747812176503982241",
      true,
    ),
    (
      "15241578753238836750560890354538942246702E40", 9, "RoundTowardNegative", "1.23456789E+40",
      true,
    ),
    (
      "9999999999999999900000000000000000E3", 5, "RoundTiesToEven", "3.1623E+18",
      true,
    ),
    ("7E0", 5, "RoundTiesToEven", "2.6458", true),
    (
      "794632655745978190225429678842854430975246930878899957663E0", 16, "RoundTowardNegative",
      "2.818922942802761E+28", true,
    ),
    (
      "9999999999999999900000000000000000E40", 2, "RoundTowardNegative", "9.9E+36",
      true,
    ),
    ("111E-7", 2, "RoundTiesToAway", "0.0033", true),
    ("81E1", 5, "RoundTiesToEven", "28.460", true),
    (
      "8212503130853487433246459747463122902063835507563123866443059783195496417412748051054197139435436050E-1",
      3, "RoundTowardZero", "2.86E+49", true,
    ),
    ("8E1", 1, "RoundTowardPositive", "9", true),
    ("10000E-2", 2, "RoundTowardNegative", "10", false),
    ("152399024E3", 2, "RoundTowardZero", "3.9E+5", true),
    (
      "80E-2", 34, "RoundTowardPositive", "0.8944271909999158785636694674925105",
      true,
    ),
    (
      "998000E2", 50, "RoundTiesToAway", "9989.9949949937412368543414284204997515127340824608",
      true,
    ),
    ("81E2", 3, "RoundTowardZero", "9E+1", false),
    ("90E0", 7, "RoundTowardNegative", "9.486832", true),
    (
      "8212503130853487433246459747463122902063835507563033243580983740334328206111868945819521308741441476E4",
      9, "RoundTowardNegative", "9.06228620E+51", true,
    ),
    ("8E40", 16, "RoundTowardNegative", "2.828427124746190E+20", true),
    ("110E-7", 2, "RoundTiesToAway", "0.0033", true),
    (
      "131786741632143466004391971173E4", 7, "RoundTiesToEven", "3.630244E+16", true,
    ),
    ("80E2", 5, "RoundTowardZero", "89.442", true),
    ("10", 19, "RoundTiesToAway", "3.162277660168379332", true),
    ("152411371E2", 5, "RoundTowardPositive", "1.2346E+5", true),
    ("91E-7", 9, "RoundTowardPositive", "0.00301662063", true),
    ("1887597580213081E0", 19, "RoundTiesToAway", "43446491", false),
    ("10", 2, "RoundTowardZero", "3.1", true),
    ("152399024E2", 7, "RoundTiesToAway", "123450.0", true),
    ("81E40", 2, "RoundTowardNegative", "9E+20", false),
    (
      "15241578753238836750437433565526596567801E0", 1, "RoundTiesToAway", "1E+20",
      true,
    ),
    (
      "15241578753238836750437433565526596567801E-7", 16, "RoundTowardNegative",
      "3.904046458898617E+16", true,
    ),
    ("10000E40", 7, "RoundTiesToEven", "1.00E+22", false),
    ("99E1", 5, "RoundTiesToEven", "31.464", true),
    ("56E0", 2, "RoundTowardPositive", "7.5", true),
    ("9901E0", 3, "RoundTiesToAway", "99.5", true),
    (
      "99E1", 50, "RoundTiesToAway", "31.464265445104546409743605410398127954258155730445",
      true,
    ),
    (
      "10100E40", 34, "RoundTiesToAway", "10049875621120890270219.26491275958", true,
    ),
    (
      "10101E40", 34, "RoundTiesToEven", "10050373127401788160936.13507657642", true,
    ),
    ("1E-7", 2, "RoundTowardZero", "0.00031", true),
    (
      "63467678437872947402574797351532528980715756230195767076020773355576814059364990058757E-1",
      19, "RoundTowardNegative", "2.519279231007808459E+42", true,
    ),
    (
      "9800E1", 34, "RoundTiesToAway", "313.0495168499705574972843136223787", true,
    ),
    ("999000E40", 19, "RoundTowardZero", "9.994998749374609101E+22", true),
    ("152411371E-2", 16, "RoundTowardZero", "1234.550003037544", true),
    ("2E-2", 3, "RoundTowardPositive", "0.142", true),
    ("111E0", 2, "RoundTowardPositive", "11", true),
    ("80E40", 5, "RoundTowardPositive", "8.9443E+20", true),
    (
      "9337779943097948140637458E-200", 7, "RoundTowardZero", "3.055778E-88", true,
    ),
    (
      "15241578753238836750560890354538942246703E2", 5, "RoundTiesToAway", "1.2346E+21",
      true,
    ),
    (
      "9999999999999997900254631487641E-7", 50, "RoundTiesToEven", "999999999999.99989501273157438204448883673426362155",
      true,
    ),
    ("81E-2", 7, "RoundTiesToAway", "0.9", false),
    ("67685E0", 16, "RoundTiesToEven", "260.1634101867517", true),
    ("8E0", 3, "RoundTowardPositive", "2.83", true),
    (
      "88603855985412572307161531121547414818665616E4", 2, "RoundTowardNegative",
      "9.4E+23", true,
    ),
    ("80E0", 2, "RoundTowardZero", "8.9", true),
    ("81E2", 3, "RoundTowardPositive", "9E+1", false),
    ("90E2", 5, "RoundTiesToEven", "94.868", true),
    ("81E1", 9, "RoundTowardZero", "28.4604989", true),
    (
      "49E-7", 34, "RoundTiesToAway", "0.002213594362117865532399225481102903", true,
    ),
    (
      "63467678437872947402574797351532528980715756230195767076020773355576814059364990058757E0",
      34, "RoundTowardZero", "7.966660431942166530800835609242201E+42", true,
    ),
    ("91E2", 34, "RoundTiesToEven", "95.39392014169456491526215860232265", true),
    ("13E2", 5, "RoundTowardNegative", "36.055", true),
    ("9800E-2", 2, "RoundTiesToEven", "9.9", true),
    ("8E-2", 9, "RoundTiesToEven", "0.282842712", true),
    ("10000E1", 16, "RoundTowardNegative", "316.2277660168379", true),
    (
      "131786741632143466004391971172E0", 50, "RoundTowardNegative", "363024436687316.49999999999999965567056272945577600",
      true,
    ),
    ("110E3", 2, "RoundTowardZero", "3.3E+2", true),
    ("57E40", 7, "RoundTowardZero", "7.549834E+20", true),
    (
      "9999999999999999800000000000000000E2", 1, "RoundTiesToAway", "1E+18", true,
    ),
    ("12E0", 3, "RoundTiesToAway", "3.46", true),
    ("48E3", 9, "RoundTowardZero", "219.089023", true),
    (
      "3E2", 50, "RoundTiesToAway", "17.320508075688772935274463415058723669428052538104",
      true,
    ),
    (
      "4437809952628429619570844079054692834117E-200", 9, "RoundTiesToEven", "6.66168894E-81",
      true,
    ),
    ("57E3", 16, "RoundTowardPositive", "238.7467277262665", true),
    (
      "15241578753238836750437433565526596567801E1", 16, "RoundTiesToEven", "3.904046458898618E+20",
      true,
    ),
    ("6E1", 1, "RoundTowardNegative", "7", true),
    ("13E3", 19, "RoundTiesToAway", "114.0175425099137979", true),
    ("9999E0", 2, "RoundTowardZero", "99", true),
    (
      "15241578753238836750437433565526596567801E3", 50, "RoundTiesToAway", "3904046458898617762507.9275737491547090065262322535",
      true,
    ),
    ("110E1", 2, "RoundTowardNegative", "33", true),
    ("998000E-2", 3, "RoundTiesToAway", "99.9", true),
    (
      "9999999999999999900000000000000001E3", 19, "RoundTowardZero", "3162277660168379316",
      true,
    ),
    (
      "15241578753238836750560890354538942246702E1", 5, "RoundTowardZero", "3.9040E+20",
      true,
    ),
    (
      "22747563994361000195523620538213242176963878201624895046040220590177812E-1",
      34, "RoundTiesToAway", "4.769440637471128038730389476208853E+34", true,
    ),
    ("90E2", 19, "RoundTowardZero", "94.86832980505137995", true),
    (
      "91E0", 50, "RoundTowardNegative", "9.5393920141694564915262158602322654025462342525054",
      true,
    ),
    (
      "63467678437872947402574797351532528980715756230195767076020773355576814059364990058757E4",
      19, "RoundTowardZero", "7.966660431942166530E+44", true,
    ),
    (
      "794632655745978190225429678814665201547219314248842621209E4", 3, "RoundTowardZero",
      "2.81E+30", true,
    ),
    (
      "63467678437872947402574797351532528980715756230195767076020773355576814059364990058756E0",
      2, "RoundTiesToEven", "8.0E+42", true,
    ),
    (
      "63467678437872947402574797351532528980715756230195767076020773355576814059364990058756E-1",
      50, "RoundTiesToEven", "2519279231007808459414362306374054165879587.0533733",
      true,
    ),
    (
      "10000000000000001062532291656020E-2", 34, "RoundTiesToAway", "316227766016837.9499999999999999960",
      true,
    ),
    ("49E1", 3, "RoundTowardPositive", "22.2", true),
    ("110E0", 16, "RoundTowardZero", "10.48808848170151", true),
    ("48E3", 9, "RoundTiesToAway", "219.089023", true),
    (
      "9999999999999999900000000000000000E-2", 1, "RoundTowardZero", "9E+15", true,
    ),
    ("999001E40", 3, "RoundTowardPositive", "1.00E+23", true),
    (
      "22747563994361000195523620538213242176963878201624895046040220590177813E4",
      2, "RoundTiesToEven", "1.5E+37", true,
    ),
    ("100E3", 2, "RoundTowardNegative", "3.1E+2", true),
    ("67685E0", 3, "RoundTowardPositive", "261", true),
    (
      "3E0", 50, "RoundTowardZero", "1.7320508075688772935274463415058723669428052538103",
      true,
    ),
    ("10000E0", 16, "RoundTowardPositive", "100", false),
    ("564176428653816733E7", 16, "RoundTiesToAway", "2375239837687.590", true),
    (
      "15241578753238836750437433565526596567800E0", 3, "RoundTowardPositive", "1.24E+20",
      true,
    ),
    (
      "99E0", 50, "RoundTiesToEven", "9.9498743710661995473447982100120600517812656367681",
      true,
    ),
    (
      "5930979583238439754089602697403626063952157456730388195682185135540822732322267012258031468110482830E-200",
      2, "RoundTiesToEven", "7.7E-51", true,
    ),
    (
      "7E1", 50, "RoundTowardNegative", "8.3666002653407554797817202578518748939281536929867",
      true,
    ),
    ("564176428653816733E7", 16, "RoundTowardZero", "2375239837687.589", true),
    (
      "10000000000000001062532291656020E0", 2, "RoundTowardZero", "3.1E+15", true,
    ),
    ("49E2", 7, "RoundTowardNegative", "7E+1", false),
    ("998000E-7", 7, "RoundTowardZero", "0.3159113", true),
    ("33827E7", 7, "RoundTowardPositive", "581609.9", true),
    (
      "15241578753238836750437433565526596567800E1", 2, "RoundTiesToAway", "3.9E+20",
      true,
    ),
    ("111E-7", 5, "RoundTowardPositive", "0.0033317", true),
    (
      "9999999999999999900000000000000000E40", 19, "RoundTiesToAway", "9.999999999999999950E+36",
      true,
    ),
    ("10000E3", 16, "RoundTowardNegative", "3162.277660168379", true),
    (
      "4039123701769153979134508E0", 19, "RoundTiesToEven", "2009757125069.881169",
      true,
    ),
    (
      "8334866953543484002137827088058861968194435369768369001404352296314512E7",
      3, "RoundTowardNegative", "2.88E+38", true,
    ),
    (
      "380659199192026344556587842803338203826622307044887207160916342785459092330369704938700151497179409179474642935844E-1",
      16, "RoundTowardZero", "1.951048946572141E+56", true,
    ),
    (
      "9999999999999999900000000000000001E0", 3, "RoundTiesToEven", "1.00E+17", true,
    ),
    ("10100E3", 2, "RoundTowardPositive", "3.2E+3", true),
    ("9800E3", 1, "RoundTiesToAway", "3E+3", true),
    ("998000E0", 19, "RoundTowardPositive", "998.9994994993741237", true),
    ("91E2", 3, "RoundTowardNegative", "95.3", true),
    ("10000E-7", 19, "RoundTowardPositive", "0.03162277660168379332", true),
    ("9800E-7", 9, "RoundTiesToEven", "0.0313049517", true),
  ]
  for case in cases {
    let (operand, precision, mode, expected, inexact) = case
    let ctx = DecimalContext::new(
      precision~,
      e_max=999999,
      rounding=modes[mode],
    )
    let (value, flags) = sqrt_route_value(operand).sqrt_ctx(ctx)
    assert_eq(
      value.to_sci_string(),
      expected,
      msg="\{operand} p=\{precision} \{mode}",
    )
    assert_eq(
      flags.inexact(),
      inexact,
      msg="flags \{operand} p=\{precision} \{mode} \{expected}",
    )
  }
}

///|
// oracle: E
// source: the previous sqrt_ctx (reference_sqrt_ctx above), value, flags and cohort compared with `identical` and `==`
// underneath: A (the CPython test above covers the same routes on its operands)
// shares: nothing
test "sqrt_ctx equals the previous route on digit counts at every unit boundary, exponents, precisions and rounding modes" {
  let counts = [
    1, 2, 8, 9, 10, 17, 18, 19, 20, 26, 27, 28, 34, 35, 36, 50, 100, 163, 164, 300,
    1000,
  ]
  let exponents = [0, 1, 2, -1, -2, 5, -37, 60, -61, 999]
  let precisions = [1, 2, 7, 9, 16, 18, 19, 34, 100, 181, 182, 500]
  for count in counts {
    for salt in 0..<2 {
      let digits = sqrt_route_digits(count, salt + count)
      for exponent in exponents {
        let operand = sqrt_route_value(digits + "E" + exponent.to_string())
        // the square of the operand's root (a perfect square) and its neighbours too
        let square = operand.mul_ctx(
            operand,
            DecimalContext::new(precision=2 * count + 2, e_max=999999),
          ).0
        for
          subject in [
            operand,
            square,
            square.add_ctx(
              Decimal::from_int(1),
              DecimalContext::new(precision=2 * count + 3, e_max=999999),
            ).0,
          ] {
          for precision in precisions {
            for mode in sqrt_route_modes() {
              let ctx = DecimalContext::new(
                precision~,
                e_max=999999,
                rounding=mode,
              )
              assert_eq(
                sqrt_route_same(
                  subject.sqrt_ctx(ctx),
                  subject.reference_sqrt_ctx(ctx),
                ),
                true,
              )
            }
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: values written out: sqrt of 0, -0, 0E+3, negative, infinity, NaN follow IEEE 754-2019 9.2.1 / GDA 3.1 (exponent floor(q/2), -0 stays -0)
// shares: nothing
test "sqrt_ctx keeps zero, negative, infinite and NaN operands" {
  let ctx = DecimalContext::new(precision=9, e_max=999999)
  assert_eq(sqrt_route_value("0E+3").sqrt_ctx(ctx).0.to_sci_string(), "0E+1")
  assert_eq(sqrt_route_value("-0").sqrt_ctx(ctx).0.to_sci_string(), "-0")
  assert_eq(sqrt_route_value("-4").sqrt_ctx(ctx).1.invalid_operation(), true)
  assert_eq(
    sqrt_route_value("Infinity").sqrt_ctx(ctx).0.to_sci_string(),
    "Infinity",
  )
  assert_eq(sqrt_route_value("NaN").sqrt_ctx(ctx).0.is_nan(), true)
}
