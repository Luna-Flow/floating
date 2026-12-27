# experimental/asm_rh tutorial

Compare two bounds for the same Chebyshev sum, then enclose the sum at an
integer that exceeds `UInt64`.

| I want to | Use |
| --- | --- |
| Enclose the log of a prime product | `@asm_rh.chebyshev_theta` |
| Enclose the log of a least common multiple | `@asm_rh.chebyshev_psi` |
| Use an exact `BinCoeff` | `chebyshev_theta_coeff` or `chebyshev_psi_coeff` |

## Quick start

Import `Luna-Flow/floating/experimental/asm_rh` and
`Luna-Flow/floating/binary`. For the comparison also import
`Luna-Flow/floating/experimental/non_rh`. Both packages use the same
bounds through $10^{19}$. For larger `UInt64` inputs, `asm_rh` uses the
Riemann hypothesis to reduce the radius. On that range the integer
endpoints fit exactly at 65 bits.

```moonbit
///|
test "compare the two bounds at the largest UInt64" {
  let n = 18446744073709551615UL
  let finite = @non_rh.chebyshev_psi(n, precision=65).unwrap()
  let rh = @asm_rh.chebyshev_psi(n, precision=65).unwrap()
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
  let theta = @asm_rh.chebyshev_theta_coeff(n, precision=66).unwrap()
  let limit = @binary.Binary::make(@binary.BinCoeff::one(), 40, 66)
  assert_true(theta.width() < limit)
  assert_true(theta.is_member(@binary.Binary::from_coefficient(n, precision=66)))
}
```

## Going further

With a one-bit endpoint precision the adjacent values on either side of
$2^{64}$ are $2^{63}$ and $2^{65}$. Higher precision distinguishes a much
smaller interval around the same center.

```moonbit
///|
test "round both endpoints outward" {
  let n = @binary.BinCoeff::parse("18446744073709551616").unwrap()
  let coarse = @asm_rh.chebyshev_psi_coeff(n, precision=1).unwrap()
  assert_eq(coarse.lower_bound().to_hex(), "0x1p63")
  assert_eq(coarse.upper_bound().to_hex(), "0x1p65")
  let fine = @asm_rh.chebyshev_psi_coeff(n, precision=66).unwrap()
  assert_true(fine.width() < coarse.width())
}
```

## Common pitfalls

Keep the original integer when constructing `BinCoeff`. Converting through
a rounded floating-point value can change the argument. A narrower
enclosure can still straddle the threshold of interest.

## Next steps

See the [API](../../api/experimental/asm_rh.md) for error cases and
the [design](../../design/experimental/asm_rh.md) for the RH bound.
