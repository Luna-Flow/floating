# experimental/assume_rh tutorial

Compare two bounds for the same Chebyshev sum, then enclose the sum at an
integer that exceeds `UInt64`.

| I want to | Use |
| --- | --- |
| Enclose the log of a prime product | `@assume_rh.chebyshev_theta` |
| Enclose the log of a least common multiple | `@assume_rh.chebyshev_psi` |
| Use an exact `BinCoeff` | `chebyshev_theta_coeff` or `chebyshev_psi_coeff` |
| Divide wide values at lower precision | `@assume_rh.div_ctx` |

## Quick start

Import `Luna-Flow/floating/experimental/assume_rh` and
`Luna-Flow/floating/binary`. For the comparison also import
`Luna-Flow/floating/experimental/non_rh`. Both packages use the same
bounds through $10^{19}$. For larger `UInt64` inputs, `assume_rh` uses the
Riemann hypothesis to reduce the radius. On that range the integer
endpoints fit exactly at 65 bits.

```moonbit
///|
test "compare the two bounds at the largest UInt64" {
  let n = 18446744073709551615UL
  let finite = @non_rh.chebyshev_psi(n, precision=65).unwrap()
  let rh = @assume_rh.chebyshev_psi(n, precision=65).unwrap()
  assert_true(rh.subset(finite))
  assert_true(rh.width() < finite.width())
}
```

## Everyday tasks

Parse $2^{64}$ as an integer coefficient. The upper and lower bounds
enclose $\theta(2^{64})$ within an interval narrower than $2^{40}$.

```moonbit
///|
test "enclose a sum beyond the word range" {
  let n = @binary.BinCoeff::parse("10000000000000000", radix=16).unwrap()
  let theta = @assume_rh.chebyshev_theta_coeff(n, precision=66).unwrap()
  let limit = @binary.Binary::make(@binary.BinCoeff::one(), 40, 66)
  assert_true(theta.width() < limit)
  assert_true(theta.is_member(@binary.Binary::from_coefficient(n, precision=66)))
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
  let (result, flags) = @assume_rh.div_ctx(x, y, ctx)
  assert_eq(result.to_hex(), "0x1aaaaaaaaaaaabp-52")
  assert_true(flags.inexact())
}
```

## Going further

At $n=25\times2^{59}$, the nearest 25-bit rounding boundaries are
$2^{38}=274877906944$ away. The RH radius is $269161779200$.
The two [unconditional bounds](non_rh.md) have radii $275961779200$
and $281161779200$. Only the RH enclosure lies entirely inside the
rounding cell. Request exact integer endpoints first, then round both
to the target precision.

```moonbit
///|
test "certify one rounded value for both sums" {
  let n = 25UL << 59
  let bounds = @assume_rh.chebyshev_psi(n, precision=65).unwrap()
  let lo = bounds.lower_bound().with_precision(25, RoundTiesToEven)
  let hi = bounds.upper_bound().with_precision(25, RoundTiesToEven)
  assert_eq(lo.to_hex(), "0x19p59")
  assert_true(lo == hi)
}
```

With a one-bit endpoint precision the adjacent values on either side of
$2^{64}$ are $2^{63}$ and $2^{65}$. Higher precision distinguishes a much
smaller interval around the same center.

```moonbit
///|
test "round both endpoints outward" {
  let n = @binary.BinCoeff::parse("18446744073709551616").unwrap()
  let coarse = @assume_rh.chebyshev_psi_coeff(n, precision=1).unwrap()
  assert_eq(coarse.lower_bound().to_hex(), "0x1p63")
  assert_eq(coarse.upper_bound().to_hex(), "0x1p65")
  let fine = @assume_rh.chebyshev_psi_coeff(n, precision=66).unwrap()
  assert_true(fine.width() < coarse.width())
}
```

## Common pitfalls

Keep the original integer when constructing `BinCoeff`. Converting through
a rounded floating-point value can change the argument. A narrower
enclosure can still straddle the threshold of interest.

## Next steps

See the [API](../../api/experimental/assume_rh.md) for error cases and
the [design](../../design/experimental/assume_rh.md) for the RH bound.
