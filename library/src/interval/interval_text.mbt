// Text output of intervals (IEEE 1788-2015 13.3 `intervalToText` and 13.4 `intervalToExact`,
// `exactToInterval`).
//
// Three renderings, by what they promise:
// - `Show` (and `to_string`): the portable inf-sup literal `[l, u]` (`[l, u]_dec` for a
//   decorated interval). Each decimal bound is rounded outward, so the text is a literal of an
//   interval containing the value (13.3), and it reads back at the same precision with at most
//   one unit in the last place of widening at each end.
// - `to_exact_string`: hexadecimal bounds, which are exact (13.4); `from_exact_string` recovers
//   the datum (`identical`).
// - `to_midpoint_radius_string`: the midpoint-radius view `m +/- r`; it is not a literal.

///|
/// A bound whose leading bit is beyond this magnitude is written in hexadecimal by `Show`:
/// its decimal expansion needs a power of ten of that size, which costs more than the text is
/// worth (the library's exponent range reaches 2^30).
let interval_text_decimal_exponent_limit : Int32 = 4096

///|
fn text_ctx(
  precision : Int32,
  rounding : @binary.BinaryRoundingMode,
) -> @binary.BinaryContext {
  @binary.BinaryContext::new(precision~, rounding~)
}

///|
/// `d.ddde+x` without trailing zeros of the mantissa and without `e+0`.
fn tidy_scientific(text : String) -> String {
  let at = match text.find("e") {
    Some(index) => index
    None => return text
  }
  let mut mantissa = text[0:at].to_owned()
  let exponent = text[at + 1:].to_owned()
  if mantissa.contains(".") {
    let mut end = mantissa.length()
    while end > 1 && mantissa.unsafe_get(end - 1) == '0' {
      end -= 1
    }
    if end > 1 && mantissa.unsafe_get(end - 1) == '.' {
      end -= 1
    }
    mantissa = mantissa[0:end].to_owned()
  }
  if exponent == "+0" || exponent == "-0" {
    mantissa
  } else {
    mantissa + "e" + exponent
  }
}

///|
/// `text` (the `d.ddde+x` form of `to_decimal_string_ctx`, directed rounding) cut to `digits`
/// significant digits and rounded in the same direction: the dropped digits are looked at and the
/// magnitude is raised by one unit in the last place when `away` (the direction is away from zero)
/// and any dropped digit is nonzero. The grid of `digits` digits is contained in the grid of the
/// longer text, so the directed rounding of a directed rounding is the directed rounding of the
/// value: the result is what `to_decimal_string_ctx(digits)` would print.
fn decimal_text_cut(text : String, digits : Int32, away : Bool) -> String {
  let negative = text.has_prefix("-")
  let at = match text.find("e") {
    Some(index) => index
    None => return text
  }
  let start = if negative { 1 } else { 0 }
  let kept : Array[Int32] = []
  let mut dropped_nonzero = false
  for i in start..<at {
    let ch = text.unsafe_get(i)
    if ch == '.' {
      continue
    }
    let digit = ch.to_int() - 48
    if kept.length() < digits.to_int() {
      kept.push(digit)
    } else if digit != 0 {
      dropped_nonzero = true
    }
  }
  let mut exponent = 0
  let mut exponent_negative = false
  for i in (at + 1)..<text.length() {
    let ch = text.unsafe_get(i)
    if ch == '-' {
      exponent_negative = true
    } else if ch != '+' {
      exponent = exponent * 10 + (ch.to_int() - 48)
    }
  }
  if exponent_negative {
    exponent = -exponent
  }
  if away && dropped_nonzero {
    let mut i = kept.length() - 1
    while i >= 0 {
      if kept[i] == 9 {
        kept[i] = 0
        i -= 1
      } else {
        kept[i] = kept[i] + 1
        break
      }
    }
    if i < 0 {
      // 99..9 rounded up: 100..0, one decade higher
      kept[0] = 1
      exponent += 1
    }
  }
  let sb = StringBuilder()
  if negative {
    sb.write_char('-')
  }
  for i in 0..<kept.length() {
    if i == 1 {
      sb.write_char('.')
    }
    sb.write_char((kept[i] + 48).unsafe_to_char())
  }
  sb.write_char('e')
  sb.write_char(if exponent < 0 { '-' } else { '+' })
  sb.write_string(exponent.abs().to_string())
  sb.to_string()
}

///|
/// Whether the decimal `text`, rounded in the outward direction, read back at `precision` in
/// the same direction, is at most one unit in the last place from `x`.
fn endpoint_text_close_enough(
  x : @binary.Binary,
  text : String,
  upward : Bool,
  precision : Int32,
) -> Bool {
  let direction = if upward {
    @binary.BinaryRoundingMode::RoundTowardPositive
  } else {
    @binary.BinaryRoundingMode::RoundTowardNegative
  }
  let context = text_ctx(precision, direction)
  match @binary.Binary::from_string_ctx(text, context) {
    Ok((r, _)) =>
      if upward {
        r.compare(x) == 0 || r.next_down_ctx(context).0.compare(x) <= 0
      } else {
        r.compare(x) == 0 || r.next_up_ctx(context).0.compare(x) >= 0
      }
    Err(_) => false
  }
}

///|
/// The text of one finite or infinite bound: `upward` says whether the bound is an upper one
/// (rounded up) or a lower one (rounded down). The fewest significant digits that keep the
/// text within one unit in the last place of the bound are used (found by bisection: the
/// distance does not grow with the digit count).
fn endpoint_text(
  x : @binary.Binary,
  upward : Bool,
  precision : Int32,
) -> String {
  if x.is_infinite() {
    return if x.is_sign_minus() { "-inf" } else { "inf" }
  }
  if x.is_zero() {
    return "0"
  }
  let top = match x.ilogb() {
    Some(value) => value
    None => 0
  }
  if top.abs() > interval_text_decimal_exponent_limit {
    return exact_bound_text(x)
  }
  let mut low : Int32 = 1
  let mut high : Int32 = (precision.to_double() * 0.30102999566398120)
    .ceil()
    .to_int() +
    3
  let direction = if upward {
    @binary.BinaryRoundingMode::RoundTowardPositive
  } else {
    @binary.BinaryRoundingMode::RoundTowardNegative
  }
  // one conversion at the longest length; every shorter text is a rounding of it
  let full = x.to_decimal_string_ctx(high, text_ctx(precision, direction)).0
  let away = upward != x.is_sign_minus()
  let mut best = full
  while low < high {
    let middle = (low + high) / 2
    let text = decimal_text_cut(full, middle, away)
    if endpoint_text_close_enough(x, text, upward, precision) {
      best = text
      high = middle
    } else {
      low = middle + 1
    }
  }
  tidy_scientific(best)
}

///|
/// The inf-sup literal of an interval: `[empty]`, `[entire]` or `[l, u]` with bounds rounded
/// outward (13.3). `from_string(text, precision=self.precision())` contains the interval.
fn interval_portable_text(x : Interval) -> String {
  if x.is_empty() {
    "[empty]"
  } else if x.is_entire() {
    "[entire]"
  } else {
    let p = x.precision()
    "[" +
    endpoint_text(x.lo_, false, p) +
    ", " +
    endpoint_text(x.hi_, true, p) +
    "]"
  }
}

///|
fn exact_bound_text(x : @binary.Binary) -> String {
  if x.is_infinite() {
    return if x.is_sign_minus() { "-inf" } else { "inf" }
  }
  // A zero bound is written without a sign (13.4: no signed zero): the observers return -0 for
  // a zero lower bound (12.12.8), and the text of [0, 1] is [0x0p0, 0x1p0], like the literal.
  if x.is_zero() {
    return "0x0p0"
  }
  // The stored coefficient of a nonzero finite `Binary` is odd, so the text is the value's
  // and does not depend on how it was made: every constructor and operation builds the value
  // through `normalize_finite` (binary.mbt), which strips the trailing zero bits into the
  // exponent (`normalize_finite_odd`, the `final_shift` step). The test "the stored coefficient
  // is odd" in interval_text_wbtest.mbt guards the invariant.
  (if x.is_sign_minus() { "-" } else { "" }) +
  "0x" +
  x.coefficient().to_radix_string(16) +
  "p" +
  x.exponent2().to_string()
}

///|
/// `[empty]`, `[entire]` or `[l, u]` with hexadecimal bounds that are the bounds themselves
/// (an infinite bound is `inf` or `-inf`): IEEE 1788-2015 13.4 `intervalToExact`.
/// `from_exact_string` gives back an identical interval when it is told the precision.
pub fn Interval::to_exact_string(self : Interval) -> String {
  if self.is_empty() {
    "[empty]"
  } else if self.is_entire() {
    "[entire]"
  } else {
    "[" + exact_bound_text(self.lo_) + ", " + exact_bound_text(self.hi_) + "]"
  }
}

///|
/// The midpoint-radius view `m +/- r` (an interval with an infinite bound is shown as
/// `[l, u]` of binary numbers, an empty one as `[empty]`). It is for reading, not a literal
/// of the standard: use `to_string` or `to_exact_string` for text that can be parsed back.
/// Both numbers are written as `Binary::to_string` writes them, so the cost does not depend
/// on the exponent range (an interval whose bounds have exponents a billion apart is written
/// in a few characters).
pub fn Interval::to_midpoint_radius_string(self : Interval) -> String {
  if self.is_empty() {
    "[empty]"
  } else if self.is_common_interval() {
    self.midpoint().to_string() + " +/- " + self.radius().to_string()
  } else {
    "[" + self.lo_.to_string() + ", " + self.hi_.to_string() + "]"
  }
}

///|
/// The two bound strings of an exact text, or the reason it is not one: `[l, u]` with each
/// bound `inf`, `-inf`, `+inf` or a hexadecimal number (a decimal bound is refused, because
/// reading it would round). `[empty]` and `[entire]` are the other two forms.
fn exact_text_bounds(
  s : String,
) -> Result[(String, String)?, @def.ArithmeticError] {
  let body = s.trim().to_owned()
  let lowered = body.to_lower()
  if lowered == "[empty]" || lowered == "[entire]" {
    return Ok(None)
  }
  if !body.has_prefix("[") || !body.has_suffix("]") {
    return Err(lit_error("an exact text is [l, u], [empty] or [entire]"))
  }
  let inner = body[1:body.length() - 1].to_owned()
  let parts = inner.split(",").map(fn(p) { p.to_owned() }).collect()
  if parts.length() != 2 {
    return Err(lit_error("an exact text has two bounds"))
  }
  let bounds = []
  for part in parts {
    let bound = part.trim().to_owned()
    let lower = bound.to_lower()
    let magnitude = if lower.has_prefix("-") || lower.has_prefix("+") {
      lower[1:].to_owned()
    } else {
      lower
    }
    if !(magnitude.has_prefix("0x") ||
      magnitude == "inf" ||
      magnitude == "infinity") {
      return Err(
        lit_error(
          "an exact text has hexadecimal bounds, `" + bound + "` is not",
        ),
      )
    }
    bounds.push(bound)
  }
  Ok(Some((bounds[0], bounds[1])))
}

///|
/// The number of hexadecimal digits of the mantissa of a hexadecimal bound text (the point is
/// not a digit): four times it is at least the bit count of the number. It only sizes the
/// context of the reader; it does not decide exactness.
fn hex_mantissa_digits(text : String) -> Int32 {
  let lower = text.to_lower()
  let mut count = 0
  let mut seen_x = false
  for c in lower {
    if !seen_x {
      if c == 'x' {
        seen_x = true
      }
    } else if c == 'p' {
      break
    } else if c != '.' {
      count += 1
    }
  }
  count
}

///|
/// One bound of an exact text, read exactly: the converter of IEEE 754-2019 5.12.3
/// (`Binary::from_hex_ctx`) in a context wide enough for the digits of the text and for the
/// precision of the interval, so that it rounds only when the bound cannot be represented
/// at all, and then reports `inexact` (the test of the reader, not a count of digits). The
/// bound must be a number of the format of the interval (every stored bound is one): a bound
/// with more significant bits than `precision`, one finer than the grid of `precision` bits
/// below the range floor, or one beyond the exponent range of the library is refused, and
/// the error names the reason.
fn exact_bound(
  text : String,
  precision : Int32,
) -> Result[@binary.Binary, @def.ArithmeticError] {
  let wide = Int64::max(
    precision.to_int64(),
    4L * hex_mantissa_digits(text).to_int64(),
  )
  if wide > @binary.binary_precision_max.to_int64() {
    return Err(
      lit_error("the bound `" + text + "` has more bits than the library holds"),
    )
  }
  match
    @binary.Binary::from_hex_ctx(
      text,
      @binary.BinaryContext::new(precision=wide.to_int()),
    ) {
    Err(error) => Err(error)
    Ok((value, flags)) =>
      if flags.inexact() {
        Err(
          lit_error(
            "the bound `" +
            text +
            "` is beyond the exponent range of the library",
          ),
        )
      } else if value.is_zero() || value.is_infinite() {
        Ok(value)
      } else if value.coefficient().bit_length() > precision {
        Err(
          lit_error(
            "the bound `" +
            text +
            "` has more than \{precision} significant bits, so it is not a number of the format of the interval",
          ),
        )
      } else if value.exponent2() < @binary.binary_value_e_min - precision + 1 {
        Err(
          lit_error(
            "the bound `" +
            text +
            "` is finer than the grid of the format below the range floor",
          ),
        )
      } else {
        Ok(value)
      }
  }
}

///|
/// IEEE 1788-2015 13.4 `exactToInterval`: the interval of an exact text, read exactly and
/// never widened, so `from_exact_string(x.to_exact_string(), precision=x.precision())` is
/// `identical` to `x` for every interval of the type. The call is refused (a parse error
/// naming the reason) for what cannot be an interval of the format of `precision` bits: a
/// decimal or malformed bound, a bound that is not a number of the format (more significant
/// bits than `precision`, finer than its grid, beyond the exponent range), a lower bound
/// above the upper one. A point after the digits, leading and trailing zero digits and upper
/// case are read.
pub fn Interval::from_exact_string(
  s : String,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  match literal_precision_error(precision) {
    Some(error) => return Err(error)
    None => ()
  }
  match exact_text_bounds(s) {
    Err(error) => Err(error)
    Ok(None) =>
      if s.trim().to_owned().to_lower() == "[empty]" {
        Ok(Interval::empty(precision~))
      } else {
        Ok(Interval::entire(precision~))
      }
    Ok(Some((lower_text, upper_text))) =>
      match exact_bound(lower_text, precision) {
        Err(error) => Err(error)
        Ok(lower) =>
          match exact_bound(upper_text, precision) {
            Err(error) => Err(error)
            Ok(upper) =>
              match interval_validation_error(lower, upper) {
                Some(reason) =>
                  Err(lit_error("an exact text is not an interval: " + reason))
                None => Ok(store_interval(lower, upper, precision))
              }
          }
      }
  }
}

///|
/// The decorated exact text: `[nai]`, or the exact text of the interval, `_`, and the
/// decoration.
pub fn DecoratedInterval::to_exact_string(self : DecoratedInterval) -> String {
  if self.is_nai() {
    "[nai]"
  } else {
    self.interval_.to_exact_string() + "_" + self.decoration_.to_string()
  }
}

///|
/// `exactToInterval` for a decorated interval: `[nai]` or an exact text followed by `_` and a
/// decoration (`trv`, `def`, `dac`, `com`); see `Interval::from_exact_string`.
pub fn DecoratedInterval::from_exact_string(
  s : String,
  precision~ : Int32 = 53,
) -> Result[DecoratedInterval, @def.ArithmeticError] {
  let body = s.trim().to_owned()
  if body.to_lower() == "[nai]" {
    return Ok(DecoratedInterval::nai(precision~))
  }
  let cut = match body.rev_find("_") {
    Some(index) => index
    None =>
      return Err(
        lit_error("an exact decorated text ends with _trv, _def, _dac or _com"),
      )
  }
  let interval_text = body[0:cut].to_owned()
  let decoration = match body[cut + 1:].to_owned().to_lower() {
    "trv" => Trv
    "def" => Def
    "dac" => Dac
    "com" => Com
    other => return Err(lit_error("unknown decoration `" + other + "`"))
  }
  match Interval::from_exact_string(interval_text, precision~) {
    Err(error) => Err(error)
    Ok(interval) => {
      let result = DecoratedInterval::new(interval, decoration~)
      if result.decoration() == decoration {
        Ok(result)
      } else {
        Err(
          lit_error(
            "the decoration `" +
            decoration.to_string() +
            "` does not fit the interval",
          ),
        )
      }
    }
  }
}
