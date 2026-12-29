///|
/// IEEE 754-2019 §5.4.2 convertFormat between decimal interchange formats:
/// "For conversions between decimal formats, the preferred exponent is
/// Q(source)." The value is rounded once, in the rounding direction of the
/// destination context, to the precision and the exponent range of `format`
/// (decimal32, decimal64 or decimal128 of the interchange formats), with the
/// flags of that rounding: a conversion to a wider format is exact and keeps
/// the quantum of the source (a cohort member is not renormalized), a narrower
/// one is rounded, can overflow, underflow and fold the exponent down
/// (`clamped`). A signaling NaN gives a quiet NaN and the invalid operation
/// exception; the payload of a NaN is kept when the destination holds it
/// (at most `p - 1` digits, §6.2.3) and reduced to its low digits otherwise,
/// the rule of the interchange encoders; the sign of a NaN is kept.
pub fn Decimal::convert_format(
  self : Decimal,
  format : DecimalInterchangeFormat,
) -> (Decimal, DecimalFlags) {
  self.apply_ctx(format.context())
}

///|
/// Here bits = floor(log2 |x|) + 1 and |bits| < 2^31. Multiplying
/// by floor(2^32 * log10(2)) fits in Int64 and costs less than half
/// a decimal exponent of error before the signed shift. The unknown
/// significand costs at most log10(2) more. Thus the two floors
/// differ by at most one, including for negative exponents.
fn binary_decimal_magnitude(bits : Int64) -> Int64 {
  (bits * 1_292_913_986L) >> 32
}

///|
/// The exact decimal value of a finite nonzero binary float `c * 2^e` with the
/// exponent closest to the preferred exponent 0 (IEEE 754-2019 §5.4.2: "For
/// exact conversions from binary to decimal formats, the preferred exponent is
/// 0"). With `c` odd, `c * 2^-k = c * 5^k * 10^-k` has no trailing zero, and an
/// integer keeps exponent 0.
fn decimal_exact_from_binary(x : @binary.Binary) -> Decimal {
  let mut coefficient = BigInt::from_octets(x.coefficient().to_bytes_be())
  let mut exponent = x.exponent2()
  let zeros = x.coefficient().to_kernel().ctz()
  if zeros > 0 {
    coefficient = coefficient >> zeros
    exponent = exponent + zeros
  }
  let signed = if x.is_sign_minus() { -coefficient } else { coefficient }
  if exponent >= 0 {
    let integer = signed << exponent
    decimal_from_integer_parts(
      integer,
      0,
      abs_bigint(integer).to_string().length(),
    )
  } else {
    let k = -exponent
    decimal_from_integer_parts(
      signed * pow5(k),
      -k,
      (abs_bigint(signed) * pow5(k)).to_string().length(),
    )
  }
}

///|
/// IEEE 754-2019 §5.4.2 convertFormat from a binary format to a decimal
/// format: "If the conversion is to a format in a different radix ... the
/// result shall be rounded as specified in Clause 4"; "For inexact conversions
/// from binary to decimal formats, the preferred exponent is the least
/// possible. For exact conversions from binary to decimal formats, the
/// preferred exponent is 0." The exact value `c * 2^e` is formed as a decimal
/// and rounded once by the context (precision, exponent range, direction),
/// with the flags of that rounding; an exact result keeps the exponent closest
/// to 0 (`0.5` is `5E-1`, `96` is `96`), an inexact one has `p` digits. A value
/// beyond the exponent range, or far below it, overflows or underflows without
/// the digits being formed. The digits of an inexact conversion come from the
/// correctly rounded digit string of `Binary::to_decimal_string_ctx` at any
/// binary exponent, with one rounding (`decimal_surrogate_from_binary`), so
/// every in-range value is converted at a cost that does not grow with the
/// exponent. The sign of a zero and of a NaN is kept; a signaling NaN gives a
/// quiet NaN and the invalid operation exception; the payload is kept when the
/// destination holds it (§6.2.3). Only an unlimited precision (`exact()`) needs
/// the whole expansion, and a binary exponent beyond 2^22 in magnitude is then
/// not computed: NaN with `not_computed`.
pub fn Decimal::from_binary_ctx(
  x : @binary.Binary,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match x.classify() {
    FpClass::NaN => {
      // A conversion to a narrower format keeps the low `precision - 1` digits
      // of the payload (IEEE 754-2019 6.2.3); construction never truncates.
      let wide = BigInt::from_octets(x.nan_payload().to_bytes_be())
      let payload = if coeff_digits(coeff_from_bigint(wide)) <=
        ctx.precision - 1 {
        wide
      } else if ctx.precision == 1 {
        bigint_zero()
      } else {
        bigint_from_text(
          decimal_nan_payload_digits_low(wide, ctx.precision - 1),
        )
      }
      let value = if x.is_signaling_nan() {
        Decimal::signaling_nan(
          payload~,
          negative=x.is_sign_minus(),
          precision=ctx.precision,
        )
      } else {
        Decimal::quiet_nan(
          payload~,
          negative=x.is_sign_minus(),
          precision=ctx.precision,
        )
      }
      value.apply_ctx(ctx)
    }
    FpClass::Infinity =>
      Decimal::inf(negative=x.is_sign_minus(), precision=ctx.precision).apply_ctx(
        ctx,
      )
    FpClass::Finite =>
      if x.is_zero() {
        (if x.is_sign_minus() {
          Decimal::negative_zero(precision=ctx.precision)
        } else {
          Decimal::zero(precision=ctx.precision)
        }).apply_ctx(ctx)
      } else {
        let bits = x.coefficient().bit_length().to_int64() +
          x.exponent2().to_int64()
        let estimate = binary_decimal_magnitude(bits)
        if estimate > ctx.e_max.to_int64() + 2L {
          return decimal_range_marker(x.is_sign_minus(), ctx.e_max + 3).apply_ctx(
            ctx,
          )
        }
        if estimate < etiny(ctx).to_int64() - 3L {
          return decimal_range_marker(x.is_sign_minus(), etiny(ctx) - 3).apply_ctx(
            ctx,
          )
        }
        if ctx.precision > 0 {
          return decimal_surrogate_from_binary(x, ctx).apply_ctx(ctx)
        }
        // An unlimited precision needs the whole expansion; beyond a binary
        // exponent of 2^22 it is not computed.
        let exponent = x.exponent2().to_int64()
        if exponent > 4_194_304L || exponent < -4_194_304L {
          return (Decimal::nan(precision=ctx.precision), not_computed_flags())
        }
        decimal_exact_from_binary(x).apply_ctx(ctx)
      }
  }
}

///|
/// A decimal that rounds under `ctx` exactly like the binary value `x` does,
/// from the correctly rounded digits of `to_decimal_string_ctx`, at any exponent
/// and without the expansion `c * 5^k` (issue 423). The digits are the first
/// `p + 1` significant digits of `|x|` truncated, with the inexact flag of the
/// truncation as a sticky digit `1` appended when digits were dropped. Every
/// rounding of a decimal depends on its digits beyond the kept ones only through
/// "zero, below half, a tie, above half" (and the last kept digit), and `p + 1`
/// digits plus the sticky digit keep exactly that for every kept length up to
/// `p`: the surrogate lies strictly inside the unit of the digit after the
/// truncated ones, as `x` does, so one rounding of it, by `apply_ctx` at the
/// precision or at Etiny for a subnormal result (nothing is rounded twice), gives
/// the correctly rounded result with its flags, and the tininess of the unrounded
/// value is the one of `x` (same leading digit). An exact value keeps the
/// preferred exponent 0 of IEEE 754-2019 §5.4.2, or the member closest to it
/// (§5.2): trailing zeros of a fraction are dropped, an integer takes exponent 0,
/// and an integer of more than `p` digits is padded to `p + 1` digits so that the
/// zero `apply_ctx` rounds away leaves the `p`-digit member closest to exponent 0.
fn decimal_surrogate_from_binary(
  x : @binary.Binary,
  ctx : DecimalContext,
) -> Decimal {
  let (negative, coefficient, exponent) = decimal_surrogate_parts(
    x,
    ctx.precision,
  )
  finite_with_exponent_repr(
    negative,
    coefficient,
    exponent,
    Int32::max(1, coefficient.digits10()),
  )
}

///|
/// The sign, coefficient and exponent of the surrogate of `decimal_surrogate_from_binary`
/// for a finite non-zero `x` and a precision of `precision` digits, without any
/// context (the plain `from_binary` rounds them once, half-even).
fn decimal_surrogate_parts(
  x : @binary.Binary,
  precision : Int32,
) -> (Bool, DecCoeff, Int32) {
  let digits = precision + 1
  let (text, flags) = x.to_decimal_string_ctx(
    digits,
    @binary.BinaryContext::new(
      precision=53,
      rounding=@binary.BinaryRoundingMode::RoundTowardZero,
    ),
  )
  let sticky = flags.inexact()
  let negative = text[0] == '-'
  let body = if negative { text[1:].to_owned() } else { text }
  // d.ddd...e+x
  let split = body.find("e").unwrap()
  let mantissa = body[0:split].to_owned()
  let exponent_text = body[split + 1:].to_owned()
  let magnitude = @string.parse_int(exponent_text[1:]) catch {
    _ => abort("unexpected decimal exponent text \{exponent_text}")
  }
  let leading = if exponent_text[0] == '-' { -magnitude } else { magnitude }
  let mut coefficient = mantissa.replace(old=".", new="")
  let mut exponent = leading - digits + 1
  if sticky {
    coefficient = coefficient + "1"
    exponent = exponent - 1
  } else {
    // exact: drop the trailing zeros, then prefer the exponent 0
    let mut end = coefficient.length()
    while end > 1 && coefficient[end - 1] == '0' {
      end = end - 1
    }
    exponent = exponent + (coefficient.length() - end)
    coefficient = coefficient[0:end].to_owned()
    if exponent > 0 {
      // The member closest to the preferred exponent 0 (IEEE 754-2019 §5.2):
      // exponent 0 when the value fits in `precision` digits. Otherwise zeros
      // are appended up to `precision + 1` digits, and the one `apply_ctx`
      // rounds away is a zero: the `precision`-digit member with the exponent
      // closest to 0, flagged rounded, with no second rounding.
      let pad = Int32::min(exponent, precision + 1 - coefficient.length())
      if pad > 0 {
        coefficient = coefficient + "0".repeat(pad)
        exponent = exponent - pad
      }
    }
  }
  (negative, coeff_from_bigint(bigint_from_text(coefficient)), exponent)
}

///|
/// `+-1E<exponent>`: a value standing for every value beyond the range.
fn decimal_range_marker(negative : Bool, exponent : Int32) -> Decimal {
  finite_with_exponent_repr(negative, dec_coeff_from_int(1), exponent, 1)
}

///|
/// IEEE 754-2019 §5.4.2 convertFormat from a decimal format to a binary
/// format: the exact value `c * 10^q` is rounded once under `context`
/// (precision, exponent range, direction and tininess detection) with the
/// flags of that rounding (inexact, overflow, underflow). A zero keeps its sign
/// and an infinity converts to the infinity. A signaling NaN gives a quiet NaN
/// and the invalid operation exception; the payload of a NaN is kept when the
/// destination holds it (a binary NaN holds `p - 2` bits, §6.2.3) and reduced
/// to its low bits otherwise; the sign of a NaN is kept. The conversion is the
/// one of `Binary::from_string_ctx`, which is correctly rounded for any
/// precision and exponent and is checked against MPFR (`mpfr_strtofr`).
pub fn Decimal::to_binary_ctx(
  self : Decimal,
  context : @binary.BinaryContext,
) -> (@binary.Binary, @binary.BinaryFlags) {
  match self.classify() {
    FpClass::NaN => {
      let capacity = Int32::max(0, context.precision() - 2)
      let payload = coeff_bigint(self.coefficient_repr())
      let modulus = BigInt::from_int(1) << capacity
      let kept = payload % modulus
      let payload = @binary.BinCoeff::from_bytes_be(kept.to_octets())
      let value = if self.is_signaling_nan() {
        @binary.Binary::signaling_nan(
          payload~,
          negative=self.is_sign_minus(),
          precision=context.precision(),
        )
      } else {
        @binary.Binary::quiet_nan(
          payload~,
          negative=self.is_sign_minus(),
          precision=context.precision(),
        )
      }
      value.apply_ctx(context)
    }
    FpClass::Infinity =>
      (
        @binary.Binary::inf(
          negative=self.is_sign_minus(),
          precision=context.precision(),
        ),
        @binary.BinaryFlags::new(),
      )
    FpClass::Finite =>
      if self.coefficient_repr().is_zero() {
        (
          if self.is_sign_minus() {
            @binary.Binary::negative_zero(precision=context.precision())
          } else {
            @binary.Binary::zero(precision=context.precision())
          },
          @binary.BinaryFlags::new(),
        )
      } else {
        let text = (if self.is_sign_minus() { "-" } else { "" }) +
          coeff_bigint(self.coefficient_repr()).to_string() +
          "E" +
          self.exponent10().to_string()
        match @binary.Binary::from_string_ctx(text, context) {
          Ok(result) => result
          Err(_) =>
            (
              @binary.Binary::nan(precision=context.precision()),
              @binary.Binary::signaling_nan(precision=context.precision()).apply_ctx(
                context,
              ).1,
            )
        }
      }
  }
}
