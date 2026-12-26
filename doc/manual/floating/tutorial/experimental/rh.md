# experimental/rh tutorial

## Enclose the logarithm of an LCM

Import `Luna-Flow/floating/experimental/rh` as `@rh`. Use `chebyshev_psi` to
estimate the size of a least common multiple without building that integer for
large inputs. At eight the least common multiple is 840, so its natural logarithm
lies strictly between six and seven. Counting each prime just once gives a
product of 210 instead.

```moonbit
///|
test "distinguish a product of primes from an LCM" {
  let theta = @rh.chebyshev_theta(8UL).unwrap()
  let psi = @rh.chebyshev_psi(8UL).unwrap()
  assert_true(theta.upper_bound().compare(@binary.Binary::from_int(6)) < 0)
  assert_true(psi.lower_bound().compare(@binary.Binary::from_int(6)) > 0)
  assert_true(psi.upper_bound().compare(@binary.Binary::from_int(7)) < 0)
}
```

## Read the uncertainty

At one million the psi enclosure has radius 940. The upper theta endpoint
lies below one million. More bits refine the numerical evaluation of the
endpoints, while the uncertainty from the theorem remains.

```moonbit
///|
test "the analytic bound has a positive radius" {
  let bounds = @rh.chebyshev_psi(1000000UL, precision=113).unwrap()
  assert_eq(bounds.precision(), 113)
  assert_true(bounds.is_member(@binary.Binary::from_int(1000000)))
  assert_true(bounds.width().compare(@binary.Binary::from_int(1880)) == 0)
  assert_true(@rh.chebyshev_theta(599UL, precision=0) is Err(_))
}
```

Use the endpoints to answer a bound question. The midpoint alone cannot certify
the value of either sum. See the [API](../../api/experimental/rh.md) for the
cutoffs and the [design](../../design/experimental/rh.md) for the bounds.

## Check a threshold before computing the product

For $n=100000$ the analytic interval for $\theta(n)$ lies inside
$[99383,99985]$. Both endpoints lie below $100000$. The interval still
straddles $99500$, so a comparison with that threshold requires a tighter
enclosure. One option is to form the integer product of the primes and
enclose its logarithm. Increasing only the endpoint precision leaves this
question open.

```moonbit
///|
test "a bound can decide one threshold and leave another open" {
  let bounds = @rh.chebyshev_theta(100000UL).unwrap()
  assert_true(bounds.lower_bound().compare(@binary.Binary::from_int(99383)) > 0)
  assert_true(bounds.upper_bound().compare(@binary.Binary::from_int(99985)) < 0)
  assert_true(bounds.upper_bound().compare(@binary.Binary::from_int(100000)) < 0)
  assert_true(bounds.is_member(@binary.Binary::from_int(99500)))
}
```
