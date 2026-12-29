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
fn signed_exponent10(exponent : Int32) -> String {
  if exponent >= 0 {
    "E+" + exponent.to_string()
  } else {
    "E" + exponent.to_string()
  }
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
      if value.is_sign_minus() {
        "-Infinity"
      } else {
        "Infinity"
      }
    FpClass::NaN => {
      let prefix = if value.is_sign_minus() { "-" } else { "" }
      let kind = if value.is_signaling_nan() { "sNaN" } else { "NaN" }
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
  let prefix = if value.is_sign_minus() { "-" } else { "" }
  if value.coefficient_repr().is_zero() {
    if value.exponent10() < 0 {
      return prefix + "0." + zeros(-value.exponent10())
    }
    return prefix + "0" + zeros(value.exponent10())
  }
  let digits = value.coefficient_repr().to_string()
  if value.exponent10() >= 0 {
    prefix + digits + zeros(value.exponent10())
  } else {
    let split = digits.length() + value.exponent10()
    if split > 0 {
      prefix + digits[:split].to_owned() + "." + digits[split:].to_owned()
    } else {
      prefix + "0." + zeros(-split) + digits
    }
  }
}

///|
fn format_sci_finite(value : Decimal) -> String {
  let prefix = if value.is_sign_minus() { "-" } else { "" }
  if value.coefficient_repr().is_zero() {
    if value.exponent10() <= 0 && value.exponent10() >= -6 {
      return format_plain_finite(value)
    }
    return prefix + "0" + signed_exponent10(value.exponent10())
  }
  let adjusted = adjusted_exponent(value)
  if value.exponent10() <= 0 && adjusted >= -6 {
    return format_plain_finite(value)
  }
  let digits = value.coefficient_repr().to_string()
  let significand = if digits.length() == 1 {
    digits
  } else {
    digits[:1].to_owned() + "." + digits[1:].to_owned()
  }
  prefix + significand + signed_exponent10(adjusted)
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
    let prefix = if value.is_sign_minus() { "-" } else { "" }
    if zero_count == 0 {
      prefix + "0" + signed_exponent10_64(eng_exp)
    } else {
      prefix + "0." + zeros(zero_count) + signed_exponent10_64(eng_exp)
    }
  } else {
    let adjusted = adjusted_exponent64(value)
    let eng_exp = floor_multiple3_64(adjusted)
    if adjusted >= -6L && (value.exponent10() <= 0 || eng_exp == 0L) {
      return format_plain_finite(value)
    }
    let int_digits = (adjusted - eng_exp + 1L).to_int()
    let prefix = if value.is_sign_minus() { "-" } else { "" }
    let digits = value.coefficient_repr().to_string()
    let significand = if int_digits >= digits.length() {
      digits + zeros(int_digits - digits.length())
    } else if int_digits <= 0 {
      "0." + zeros(-int_digits) + digits
    } else if int_digits == digits.length() {
      digits
    } else {
      digits[:int_digits].to_owned() + "." + digits[int_digits:].to_owned()
    }
    prefix + significand + signed_exponent10_64(eng_exp)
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
    { ..DecimalFlags::new(), invalid_operation: true, },
  )
}

///|
fn overflow_to_infinity(negative : Bool, mode : DecimalRound) -> Bool {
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
  let flags = { ..DecimalFlags::new(), overflow: true, inexact: true, }
  if overflow_to_infinity(negative, ctx.decimal_rounding) {
    (Decimal::inf(negative~, precision~), flags)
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
    DecimalFlags::new(),
  )
}

///|
fn decimal_extreme_tiny_conversion_result(
  negative : Bool,
  magnitude : DecCoeff,
  original_digits : Int32,
  exponent10 : Int64,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard ctx.precision > 0 && !magnitude.is_zero() else { return None }
  let tiny = etiny(ctx)
  guard exponent10 < tiny.to_int64() else { return None }
  let shift = tiny.to_int64() - exponent10
  guard shift > (original_digits + 2).to_int64() else { return None }
  let precision = finite_precision_for_coeff(magnitude, ctx)
  let rounded_magnitude = huge_shift_rounded_unit_repr(
    magnitude,
    negative,
    ctx.decimal_rounding,
  )
  let adjusted = exponent10 + (original_digits - 1).to_int64()
  let subnormal = adjusted < ctx.e_min.to_int64()
  Some(
    (
      finite_with_exponent_repr(negative, rounded_magnitude, tiny, precision),
      { ..DecimalFlags::new(), inexact: true, underflow: subnormal, },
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
  let body = src[start:].to_owned()
  let lower = ascii_lower(body)
  let precision = finite_precision_for_coeff(dec_coeff_zero(), ctx)
  if lower == "inf" || lower == "infinity" {
    return Some((Decimal::inf(negative~, precision~), DecimalFlags::new()))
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
          let magnitude = match
            dec_coeff_from_decimal_digits_repr(significant_digits) {
            Some(value) => value
            None => return decimal_conversion_syntax_result(ctx)
          }
          match
            decimal_extreme_tiny_conversion_result(
              negative, magnitude, original_digits, exponent10, ctx,
            ) {
            Some(result) => return result
            None => ()
          }
          normalize_decimal_parts_ctx_wide_repr(
            negative, magnitude, exponent10, ctx,
          )
        }
        None => decimal_conversion_syntax_result(ctx)
      }
  }
}

///|
/// Parses decimal text and keeps its exponent: `"12.30"` has coefficient 12300
/// and exponent -2.
///
/// The text is an optional sign, digits with an optional decimal point and an
/// optional exponent (`E` or `e`), or `Inf`, `Infinity`, `NaN` or `sNaN` in any
/// letter case (a NaN may carry payload digits). The value is rounded once, half
/// even, to `precision` digits (default 34). Returns `Err` for text that is not
/// a number, for a precision outside `1..=decimal_precision_max`, and for a value
/// whose exponent, checked after rounding, lies outside `decimal_value_e_tiny`
/// and `decimal_value_e_max`; no context exponent range applies. Use
/// `from_string_ctx` to get an infinity or a zero with the `overflow` or
/// `underflow` flag instead.
pub fn Decimal::from_string(
  src : String,
  precision~ : Int32 = 34,
) -> Result[Decimal, @def.ArithmeticError] {
  let ctx = match DecimalContext::try_new(precision~) {
    Err(error) => return Err(error)
    Ok(ctx) => ctx
  }
  match parse_special_decimal_string_ctx(src, ctx) {
    Some((value, flags)) => {
      if flags.invalid_operation {
        return Err(
          @def.ArithmeticError::parse_error("invalid decimal literal: " + src),
        )
      }
      return Ok(value)
    }
    None => ()
  }
  match split_decimal_string_wide(src) {
    Some((negative, digits, exponent10)) => {
      let significant_digits = strip_leading_zero_digits(digits)
      let coeff = if significant_digits.length() == 0 {
        dec_coeff_zero()
      } else {
        match dec_coeff_from_decimal_digits_repr(significant_digits) {
          Some(value) => value
          None =>
            return Err(
              @def.ArithmeticError::parse_error(
                "invalid decimal literal: " + src,
              ),
            )
        }
      }
      // IEEE 754 §5.12: a valid literal converts. The digits are rounded once
      // to the precision; a value outside the stored range (after that
      // rounding, a zero included) is refused, never replaced: read the text
      // with `from_string_ctx` when a rounded value is wanted.
      match
        decimal_round_checked(
          negative,
          coeff,
          exponent10,
          precision,
          DecimalRound::HalfEven,
        ) {
        Ok(value) => Ok(value)
        Err(message) =>
          Err(
            @def.ArithmeticError::domain_error(
              "Decimal::parse: " + message + ": " + src,
            ),
          )
      }
    }
    None =>
      Err(@def.ArithmeticError::parse_error("invalid decimal literal: " + src))
  }
}

///|
/// Parses decimal text under `ctx` and returns the value with the flags of the
/// conversion. The syntax is that of `from_string`.
///
/// The value is rounded to the precision of `ctx` in its rounding direction and
/// raises `inexact` when non-zero digits are discarded; the exponent range of
/// `ctx` gives overflow and underflow results with their flags, and a large
/// exponent is folded down. Text that is not a number, or a NaN payload longer
/// than `precision - 1` digits, gives a quiet NaN with `invalid_operation`.
pub fn Decimal::from_string_ctx(
  src : String,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  parse_decimal_string_ctx(src, ctx)
}

///|
/// Formats the value with the scientific conversion of the General Decimal
/// Arithmetic (`to-scientific-string`). The coefficient is written in plain
/// digits unless the exponent is positive or the adjusted exponent is below -6,
/// when an exponent `E+n` or `E-n` follows. Special values are `Infinity`,
/// `-Infinity`, `NaN` and `sNaN`, with the payload digits of a NaN appended and
/// a leading `-` for a negative one. The exponent of the value is kept:
/// `12300E-2` is `123.00`.
pub fn Decimal::to_sci_string(self : Decimal) -> String {
  format_sci_gda(self)
}

///|
pub fn Decimal::to_eng_string(self : Decimal) -> String {
  format_eng_gda(self)
}

///|
pub impl Show for Decimal with fn to_string(self) {
  match self.classify() {
    FpClass::NaN => {
      let prefix = if self.is_sign_minus() { "-" } else { "" }
      let kind = if self.is_signaling_nan() { "snan" } else { "nan" }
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
