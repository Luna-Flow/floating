///|
// Decimal string parsing and formatting APIs.

fn zeros(n : Int32) -> String {
  let b = StringBuilder()
  for _ in 0..<n {
    b.write_char('0')
  }
  b.to_string()
}

///|
fn write_zeros(builder : StringBuilder, count : Int32) -> Unit {
  for _ in 0..<count {
    builder.write_char('0')
  }
}

///|
fn write_chars_range(
  builder : StringBuilder,
  src : String,
  start : Int32,
  end : Int32,
) -> Unit {
  for index in start..<end {
    builder.write_char(Int32::unsafe_to_char(src[index].to_int()))
  }
}

///|
fn write_signed_exponent10(builder : StringBuilder, exponent : Int32) -> Unit {
  builder.write_char('E')
  if exponent >= 0 {
    builder.write_char('+')
  }
  builder.write_string(exponent.to_string())
}

///|
fn signed_exponent10_64(exponent : Int64) -> String {
  if exponent >= 0L {
    "E+" + exponent.to_string()
  } else {
    "E" + exponent.to_string()
  }
}

///|
fn format_special_gda(value : Decimal) -> String {
  match value.classify() {
    FpClass::Infinity =>
      if value.is_signed() {
        "-Infinity"
      } else {
        "Infinity"
      }
    FpClass::NaN => {
      let prefix = if value.is_signed() { "-" } else { "" }
      let kind = if value.is_snan() { "sNaN" } else { "NaN" }
      if value.coefficient_repr().is_zero() {
        prefix + kind
      } else {
        prefix + kind + value.coefficient_repr().to_string()
      }
    }
    FpClass::Finite => abort("format_special_gda expects a special value")
  }
}

///|
fn format_plain_finite(value : Decimal) -> String {
  let builder = StringBuilder()
  if value.is_signed() {
    builder.write_char('-')
  }
  if value.coefficient_repr().is_zero() {
    if value.exponent10() < 0 {
      builder.write_string("0.")
      write_zeros(builder, -value.exponent10())
    } else {
      builder.write_char('0')
      write_zeros(builder, value.exponent10())
    }
    return builder.to_string()
  }
  let digits = value.coefficient_repr().to_string()
  if value.exponent10() >= 0 {
    builder.write_string(digits)
    write_zeros(builder, value.exponent10())
  } else {
    let split = digits.length() + value.exponent10()
    if split > 0 {
      write_chars_range(builder, digits, 0, split)
      builder.write_char('.')
      write_chars_range(builder, digits, split, digits.length())
    } else {
      builder.write_string("0.")
      write_zeros(builder, -split)
      builder.write_string(digits)
    }
  }
  builder.to_string()
}

///|
fn format_sci_finite(value : Decimal) -> String {
  if value.coefficient_repr().is_zero() {
    if value.exponent10() <= 0 && value.exponent10() >= -6 {
      return format_plain_finite(value)
    }
    let builder = StringBuilder()
    if value.is_signed() {
      builder.write_char('-')
    }
    builder.write_char('0')
    write_signed_exponent10(builder, value.exponent10())
    return builder.to_string()
  }
  let adjusted = adjusted_exponent(value)
  if value.exponent10() <= 0 && adjusted >= -6 {
    return format_plain_finite(value)
  }
  let digits = value.coefficient_repr().to_string()
  let builder = StringBuilder()
  if value.is_signed() {
    builder.write_char('-')
  }
  builder.write_char(Int32::unsafe_to_char(digits[0].to_int()))
  if digits.length() > 1 {
    builder.write_char('.')
    write_chars_range(builder, digits, 1, digits.length())
  }
  write_signed_exponent10(builder, adjusted)
  builder.to_string()
}

///|
fn floor_multiple3_64(n : Int64) -> Int64 {
  if n >= 0L {
    n - n % 3L
  } else {
    n - (n % 3L + 3L) % 3L
  }
}

///|
fn ceil_multiple3_64(n : Int64) -> Int64 {
  let floor = floor_multiple3_64(n)
  if floor == n {
    floor
  } else {
    floor + 3L
  }
}

///|
fn format_eng_finite(value : Decimal) -> String {
  if value.coefficient_repr().is_zero() {
    let exponent10 = value.exponent10().to_int64()
    if exponent10 <= 0L && exponent10 >= -6L {
      return format_plain_finite(value)
    }
    let eng_exp = ceil_multiple3_64(exponent10)
    let zero_count = (eng_exp - exponent10).to_int()
    let builder = StringBuilder()
    if value.is_signed() {
      builder.write_char('-')
    }
    builder.write_char('0')
    if zero_count > 0 {
      builder.write_char('.')
      write_zeros(builder, zero_count)
    }
    builder.write_string(signed_exponent10_64(eng_exp))
    builder.to_string()
  } else {
    let adjusted = adjusted_exponent64(value)
    let eng_exp = floor_multiple3_64(adjusted)
    if adjusted >= -6L && (value.exponent10() <= 0 || eng_exp == 0L) {
      return format_plain_finite(value)
    }
    let int_digits = (adjusted - eng_exp + 1L).to_int()
    let digits = value.coefficient_repr().to_string()
    let builder = StringBuilder()
    if value.is_signed() {
      builder.write_char('-')
    }
    if int_digits >= digits.length() {
      builder.write_string(digits)
      write_zeros(builder, int_digits - digits.length())
    } else if int_digits <= 0 {
      builder.write_string("0.")
      write_zeros(builder, -int_digits)
      builder.write_string(digits)
    } else {
      write_chars_range(builder, digits, 0, int_digits)
      builder.write_char('.')
      write_chars_range(builder, digits, int_digits, digits.length())
    }
    builder.write_string(signed_exponent10_64(eng_exp))
    builder.to_string()
  }
}

///|
fn format_sci_gda(value : Decimal) -> String {
  match value.classify() {
    FpClass::Finite => format_sci_finite(value)
    _ => format_special_gda(value)
  }
}

///|
fn format_eng_gda(value : Decimal) -> String {
  match value.classify() {
    FpClass::Finite => format_eng_finite(value)
    _ => format_special_gda(value)
  }
}

///|
fn ascii_lower(src : String) -> String {
  let b = StringBuilder()
  for i in 0..<src.length() {
    let ch = src[i]
    if ch >= 'A' && ch <= 'Z' {
      b.write_char(
        Int32::unsafe_to_char(ch.to_int() + ('a'.to_int() - 'A'.to_int())),
      )
    } else {
      b.write_char(Int32::unsafe_to_char(ch.to_int()))
    }
  }
  b.to_string()
}

///|
fn strip_leading_zero_digits(src : String) -> String {
  let mut i = 0
  while i < src.length() && src[i] == '0' {
    i += 1
  }
  if i >= src.length() {
    ""
  } else {
    src[i:].to_owned()
  }
}

///|
fn decimal_conversion_syntax_result(
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(dec_coeff_zero(), ctx)
  (
    make_special_repr(FpClass::NaN, false, dec_coeff_zero(), precision, false),
    { ..DecimalFlags::new(), conversion_syntax: true, },
  )
}

///|
fn overflow_to_infinity(negative : Bool, mode : DecimalRoundingMode) -> Bool {
  match mode {
    Down => false
    Ceiling => !negative
    Floor => negative
    ZeroFiveUp => false
    Up | HalfEven | HalfUp | HalfDown => true
  }
}

///|
fn decimal_overflow_result(
  negative : Bool,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(dec_coeff_from_int(1), ctx)
  let flags = {
    ..DecimalFlags::new(),
    overflow: true,
    rounded: true,
    inexact: true,
  }
  if overflow_to_infinity(negative, ctx.decimal_rounding) {
    (
      Decimal::inf_with_sign(
        if negative {
          Sign::Negative
        } else {
          Sign::Positive
        },
        precision~,
      ),
      flags,
    )
  } else {
    (
      finite_with_exponent_repr(
        negative,
        dec_coeff_magnitude_sub_unit(dec_coeff_power10_repr(precision), 1),
        etop(ctx, precision),
        precision,
      ),
      flags,
    )
  }
}

///|
fn decimal_zero_conversion_result(
  negative : Bool,
  exponent10 : Int64,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(dec_coeff_zero(), ctx)
  if !ctx.extended {
    return (
      finite_with_exponent_repr(false, dec_coeff_zero(), 0, precision),
      DecimalFlags::new(),
    )
  }
  let upper = if ctx.clamp && ctx.precision > 0 {
    etop(ctx, precision)
  } else {
    ctx.e_max
  }
  let lower = etiny(ctx)
  let clamped_exponent = if exponent10 > upper.to_int64() {
    upper
  } else if exponent10 < lower.to_int64() {
    lower
  } else {
    exponent10.to_int()
  }
  (
    finite_with_exponent_repr(
      negative,
      dec_coeff_zero(),
      clamped_exponent,
      precision,
    ),
    if clamped_exponent.to_int64() == exponent10 {
      DecimalFlags::new()
    } else {
      { ..DecimalFlags::new(), clamped: true, }
    },
  )
}

///|
fn decimal_extreme_tiny_conversion_result(
  negative : Bool,
  original_digits : Int32,
  exponent10 : Int64,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard ctx.precision > 0 else { return None }
  let tiny = etiny(ctx)
  guard exponent10 < tiny.to_int64() else { return None }
  let shift = tiny.to_int64() - exponent10
  guard shift > (original_digits + 2).to_int64() else { return None }
  let precision = finite_precision_for_default(ctx)
  if !ctx.extended {
    // the subset has no subnormal number: a literal this far below the range
    // underflows to the zero of the subset, whatever the rounding mode
    return Some(
      (
        finite_with_exponent_repr(false, dec_coeff_zero(), 0, precision),
        {
          ..DecimalFlags::new(),
          rounded: true,
          inexact: true,
          subnormal: true,
          underflow: true,
        },
      ),
    )
  }
  let rounded_magnitude = huge_shift_rounded_unit_repr(
    dec_coeff_from_int(1),
    negative,
    ctx.decimal_rounding,
  )
  let adjusted = exponent10 + (original_digits - 1).to_int64()
  let subnormal = adjusted < ctx.e_min.to_int64()
  Some(
    (
      finite_with_exponent_repr(negative, rounded_magnitude, tiny, precision),
      {
        ..DecimalFlags::new(),
        rounded: true,
        inexact: true,
        subnormal,
        underflow: subnormal,
        clamped: ctx.extended && rounded_magnitude.is_zero(),
      },
    ),
  )
}

///|
fn parse_special_decimal_string_ctx(
  src : String,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard src.length() > 0 else { return None }
  let mut negative = false
  let mut start = 0
  if src[0] == '-' {
    negative = true
    start = 1
  } else if src[0] == '+' {
    start = 1
  }
  guard start < src.length() else { return None }
  let first = src[start]
  guard first == 'I' ||
    first == 'i' ||
    first == 'N' ||
    first == 'n' ||
    first == 'S' ||
    first == 's' else {
    return None
  }
  let body = src[start:].to_owned()
  let lower = ascii_lower(body)
  let precision = finite_precision_for_coeff(dec_coeff_zero(), ctx)
  if lower == "inf" || lower == "infinity" {
    if !ctx.extended {
      return Some(decimal_conversion_syntax_result(ctx))
    }
    return Some(
      (
        Decimal::inf_with_sign(
          if negative {
            Sign::Negative
          } else {
            Sign::Positive
          },
          precision~,
        ),
        DecimalFlags::new(),
      ),
    )
  }
  let mut signaling = false
  let mut payload_start = 0
  if lower.length() >= 4 && lower[:4].to_owned() == "snan" {
    signaling = true
    payload_start = 4
  } else if lower.length() >= 3 && lower[:3].to_owned() == "nan" {
    payload_start = 3
  } else {
    return None
  }
  if !ctx.extended {
    return Some(decimal_conversion_syntax_result(ctx))
  }
  let payload_src = body[payload_start:].to_owned()
  for i in 0..<payload_src.length() {
    let ch = payload_src[i]
    guard ch >= '0' && ch <= '9' else {
      return Some(decimal_conversion_syntax_result(ctx))
    }
  }
  let payload_digits = strip_leading_zero_digits(payload_src)
  let payload_limit = if ctx.clamp && ctx.precision > 0 {
    precision - 1
  } else {
    precision
  }
  if payload_digits.length() > payload_limit {
    return Some(decimal_conversion_syntax_result(ctx))
  }
  let payload = if payload_digits.length() == 0 {
    dec_coeff_zero()
  } else {
    match dec_coeff_from_decimal_digits_repr(payload_digits) {
      Some(value) => value
      None => return Some(decimal_conversion_syntax_result(ctx))
    }
  }
  Some(
    (
      make_special_repr(FpClass::NaN, negative, payload, precision, signaling),
      DecimalFlags::new(),
    ),
  )
}

///|
fn parse_decimal_string_ctx(
  src : String,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match parse_special_decimal_string_ctx(src, ctx) {
    Some(result) => result
    None =>
      match split_decimal_string_wide(src) {
        Some((negative, digits, exponent10)) => {
          let significant_digits = strip_leading_zero_digits(digits)
          if significant_digits.length() == 0 {
            return decimal_zero_conversion_result(negative, exponent10, ctx)
          }
          let original_digits = significant_digits.length()
          if exponent10 + (original_digits - 1).to_int64() >
            ctx.e_max.to_int64() {
            return decimal_overflow_result(negative, ctx)
          }
          match
            decimal_extreme_tiny_conversion_result(
              negative, original_digits, exponent10, ctx,
            ) {
            Some(result) =>
              // the subset rules of a zero (sign and exponent 0, no Clamped)
              return finish_context_result(result.0, result.1, ctx, false)
            None => ()
          }
          let magnitude = match
            dec_coeff_from_decimal_digits_repr(significant_digits) {
            Some(value) => value
            None => return decimal_conversion_syntax_result(ctx)
          }
          let (value, flags) = normalize_decimal_parts_ctx_wide_repr(
            negative, magnitude, exponent10, ctx,
          )
          // the subset rules of a zero (sign and exponent 0, no Clamped) apply
          // to a literal that underflowed to zero, wherever the exponent was
          let (value, flags) = if ctx.precision > 0 &&
            !magnitude.is_zero() &&
            original_digits > finite_precision_for_coeff(magnitude, ctx) {
            (value, { ..flags, rounded: true, })
          } else {
            (value, flags)
          }
          if !ctx.extended && value.is_finite() && value.is_zero() {
            finish_context_result(value, flags, ctx, false)
          } else {
            (value, flags)
          }
        }
        None => decimal_conversion_syntax_result(ctx)
      }
  }
}

///|
/// GDA 1.70 to-number without a context (page 21): the string is read exactly
/// and rounded once to `precision` digits of coefficient. `Err` for a precision
/// outside `1..=999999999`, a string that is not a numeric string, and a NaN
/// whose payload is wider than the coefficient less one digit (page 11).
pub fn Decimal::from_string(
  src : String,
  precision~ : Int32 = 34,
) -> Result[Decimal, @def.ArithmeticError] {
  guard precision >= 1 && precision <= decimal_value_precision_limit else {
    return Err(
      @def.ArithmeticError::domain_error(
        "Decimal::from_string: precision must be within 1..=999999999, got " +
        precision.to_string(),
      ),
    )
  }
  let ctx = match DecimalContext::try_new(precision~) {
    Err(error) => return Err(error)
    Ok(ctx) => ctx
  }
  match parse_special_decimal_string_ctx(src, ctx) {
    Some((value, flags)) => {
      if flags.conversion_syntax {
        return Err(
          @def.ArithmeticError::parse_error("invalid decimal literal: " + src),
        )
      }
      if value.is_nan() &&
        !value.coefficient_repr().is_zero() &&
        value.coefficient_repr().digits10() > precision - 1 {
        return Err(
          @def.ArithmeticError::parse_error(
            "NaN payload of " +
            value.coefficient_repr().digits10().to_string() +
            " digits does not fit precision " +
            precision.to_string() +
            " (at most precision - 1 digits, GDA 1.70 page 11): " +
            src,
          ),
        )
      }
      return Ok(value)
    }
    None => ()
  }
  match split_decimal_string_wide(src) {
    Some((negative, digits, exponent10)) => {
      let significant_digits = strip_leading_zero_digits(digits)
      if significant_digits.length() == 0 {
        match
          decimal_stored_range_violation(
            negative,
            dec_coeff_zero(),
            exponent10,
            precision,
            DecimalRoundingMode::HalfEven,
            "Decimal::from_string",
          ) {
          Some(message) =>
            return Err(@def.ArithmeticError::domain_error(message))
          None => ()
        }
        Ok(
          finite_with_exponent_repr(
            negative,
            dec_coeff_zero(),
            exponent10.to_int(),
            precision,
          ),
        )
      } else {
        let coeff = match
          dec_coeff_from_decimal_digits_repr(significant_digits) {
          Some(value) => value
          None =>
            return Err(
              @def.ArithmeticError::parse_error(
                "invalid decimal literal: " + src,
              ),
            )
        }
        // The digits are read exactly and rounded once, to the precision; a
        // value outside the stored range is an error, not a silent infinity
        // or zero (read the text with a context to get a rounded value).
        match
          decimal_stored_range_violation(
            negative,
            coeff,
            exponent10,
            precision,
            DecimalRoundingMode::HalfEven,
            "Decimal::from_string",
          ) {
          Some(message) =>
            return Err(@def.ArithmeticError::domain_error(message))
          None => ()
        }
        Ok(
          context_free_round_wide(
            negative,
            coeff,
            exponent10,
            precision,
            round_to_precision=true,
            reduce=false,
          ),
        )
      }
    }
    None =>
      Err(@def.ArithmeticError::parse_error("invalid decimal literal: " + src))
  }
}

///|

///|
fn Decimal::from_string_ctx(
  src : String,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  parse_decimal_string_ctx(src, ctx)
}

///|
pub impl Show for Decimal with fn to_string(self) {
  match self.classify() {
    FpClass::NaN => {
      let prefix = if self.is_signed() { "-" } else { "" }
      let kind = if self.is_snan() { "snan" } else { "nan" }
      if self.coefficient_repr().is_zero() {
        prefix + kind
      } else {
        prefix + kind + self.coefficient_repr().to_string()
      }
    }
    FpClass::Infinity =>
      if self.signum() == Sign::Negative {
        "-inf"
      } else {
        "inf"
      }
    FpClass::Finite => {
      let pre = self.coefficient_repr().digits10() + self.exponent10()
      if self.exponent10() > 0 || pre < -5 {
        format_sci_finite(self)
      } else {
        format_plain_finite(self)
      }
    }
  }
}

///|
pub extend Decimal with Show::{to_string}

///|
pub extend Decimal with Show::{output}

///|
/// GDA 1.70 to-scientific-string (page 19): the number only, no context.
pub fn Decimal::to_sci_string(self : Decimal) -> String {
  format_sci_gda(self)
}

///|
/// GDA 1.70 to-engineering-string (page 20): the number only, no context.
pub fn Decimal::to_eng_string(self : Decimal) -> String {
  format_eng_gda(self)
}
