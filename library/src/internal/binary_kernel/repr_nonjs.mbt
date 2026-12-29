///|
/// The representation of a `Binary` (native, wasm and llvm targets). Every
/// constructor is one heap object that holds its scalars inline (a constructor
/// with several scalar fields is a single allocation), so a finite value whose
/// coefficient has at most 128 bits costs one object, not a record plus a
/// coefficient object.
///
/// The form of a finite value is unique: `Fin64` when the coefficient has at
/// most 64 bits (zero included, as `word = 0` with `exponent2 = 0`), `Fin128`
/// for 65 to 128 bits, `FinBig` beyond; a non-zero coefficient is odd. Only
/// `bin_repr_nonjs.mbt` of `binary` and the `_nonjs` fast paths match on it.
/// The type is internal: it carries no compatibility promise.
///
/// Keep the sign and precision first in every constructor and the
/// exponent next in each finite constructor. A native precision
/// lookup can then read the same slot regardless of the tag.
#derive(Eq)
pub(all) enum BinRepr {
  Fin64(
    negative~ : Bool,
    precision~ : Int32,
    exponent2~ : Int32,
    word~ : UInt64,
  )
  Fin128(
    negative~ : Bool,
    precision~ : Int32,
    exponent2~ : Int32,
    high~ : UInt64,
    low~ : UInt64,
  )
  FinBig(
    negative~ : Bool,
    precision~ : Int32,
    exponent2~ : Int32,
    coefficient~ : Coeff,
  )
  Inf(negative~ : Bool, precision~ : Int32)
  NaN(negative~ : Bool, precision~ : Int32, signaling~ : Bool, payload~ : Coeff)
}

///|
/// Keep the public Binary debug representation in its original field
/// order independently of the internal payload layout.
pub impl Debug for BinRepr with fn to_repr(self) {
  match self {
    Fin64(negative~, word~, exponent2~, precision~) =>
      @debug.Repr::ctor("Fin64", [
        (Some("negative"), @debug.Repr(negative)),
        (Some("word"), @debug.Repr(word)),
        (Some("exponent2"), @debug.Repr(exponent2)),
        (Some("precision"), @debug.Repr(precision)),
      ])
    Fin128(negative~, high~, low~, exponent2~, precision~) =>
      @debug.Repr::ctor("Fin128", [
        (Some("negative"), @debug.Repr(negative)),
        (Some("high"), @debug.Repr(high)),
        (Some("low"), @debug.Repr(low)),
        (Some("exponent2"), @debug.Repr(exponent2)),
        (Some("precision"), @debug.Repr(precision)),
      ])
    FinBig(negative~, coefficient~, exponent2~, precision~) =>
      @debug.Repr::ctor("FinBig", [
        (Some("negative"), @debug.Repr(negative)),
        (Some("coefficient"), @debug.Repr(coefficient)),
        (Some("exponent2"), @debug.Repr(exponent2)),
        (Some("precision"), @debug.Repr(precision)),
      ])
    Inf(negative~, precision~) =>
      @debug.Repr::ctor("Inf", [
        (Some("negative"), @debug.Repr(negative)),
        (Some("precision"), @debug.Repr(precision)),
      ])
    NaN(negative~, signaling~, payload~, precision~) =>
      @debug.Repr::ctor("NaN", [
        (Some("negative"), @debug.Repr(negative)),
        (Some("signaling"), @debug.Repr(signaling)),
        (Some("payload"), @debug.Repr(payload)),
        (Some("precision"), @debug.Repr(precision)),
      ])
  }
}
