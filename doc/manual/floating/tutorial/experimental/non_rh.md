# experimental/non_rh tutorial

Use the endpoints of a Chebyshev enclosure to decide whether a product or
a least common multiple exceeds a threshold. Work in natural logarithms
so the comparison can avoid constructing a large integer.

| I want to | Use |
| --- | --- |
| Count each prime once | `@non_rh.chebyshev_theta` |
| Count each power of a prime | `@non_rh.chebyshev_psi` |
| Supply an integer wider than 64 bits | [`assume_rh`](assume_rh.md) |
| Divide wide values at lower precision | `@non_rh.div_ctx` |

## Quick start

Import `Luna-Flow/floating/experimental/non_rh` and
`Luna-Flow/floating/binary`. At eight the primes multiply to 210 and the
least common multiple is 840. Their logarithms lie on opposite sides of six.

```moonbit
///|
test "distinguish a product of primes from an LCM" {
  let theta = @non_rh.chebyshev_theta(8UL).unwrap()
  let psi = @non_rh.chebyshev_psi(8UL).unwrap()
  let six = @binary.Binary::from_int(6)
  assert_true(theta.upper_bound() < six)
  assert_true(psi.lower_bound() > six)
  assert_true(psi.upper_bound() < @binary.Binary::from_int(7))
}
```

## Everyday tasks

At one million the estimate of $\psi$ has radius 940. Its endpoints fit
exactly at 113 bits. Raising the precision further leaves the width at 1880.

```moonbit
///|
test "read the width of an estimate" {
  let bounds = @non_rh.chebyshev_psi(1000000UL, precision=113).unwrap()
  assert_eq(bounds.precision(), 113)
  assert_true(bounds.is_member(@binary.Binary::from_int(1000000)))
  assert_true(bounds.width() == @binary.Binary::from_int(1880))
}
```

## Divide wide values at lower precision

Let $D = 2^{128}+3$. The two wide coefficients $5D$ and $3D$ give the
quotient $5/3$. At 53 bits it rounds upward to the nearest representable
value and raises `inexact`. The experimental kernel needs only the top
words for this example. Its rounding test works independently of RH.

```moonbit
///|
test "round a wide quotient to 53 bits" {
  let a = @binary.BinCoeff::parse("5" + "0".repeat(31) + "f", radix=16).unwrap()
  let b = @binary.BinCoeff::parse("3" + "0".repeat(31) + "9", radix=16).unwrap()
  let x = @binary.Binary::from_coefficient(a, precision=131)
  let y = @binary.Binary::from_coefficient(b, precision=130)
  let ctx = @binary.BinaryContext::new(precision=53)
  let (result, flags) = @non_rh.div_ctx(x, y, ctx)
  assert_eq(result.to_hex(), "0x1aaaaaaaaaaaabp-52")
  assert_true(flags.inexact())
}
```

## Going further

The next interval proves $\theta(100000)<100000$. It contains 99500,
so a comparison with that threshold needs a tighter estimate or a direct
calculation of the prime product.

```moonbit
///|
test "decide one threshold and leave another open" {
  let bounds = @non_rh.chebyshev_theta(100000UL).unwrap()
  assert_true(bounds.lower_bound() > @binary.Binary::from_int(99383))
  assert_true(bounds.upper_bound() < @binary.Binary::from_int(99985))
  assert_true(bounds.is_member(@binary.Binary::from_int(99500)))
}
```

## Common pitfalls

A midpoint is an estimate. Compare both endpoints with the threshold and
allow an undecided result. Handle `Err` if the precision comes from a user
or a small logarithm fails certification.

## Next steps

See the [API](../../api/experimental/non_rh.md) for the input limits
and the [design](../../design/experimental/non_rh.md) for the certificates.
