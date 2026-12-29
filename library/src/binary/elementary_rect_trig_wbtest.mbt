///|
// oracle: A, S
// source: A: enclosure_rows_wbtest.mbt from tools/generate_enclosure_rows.py with GNU MPFR 4.2.2 sin and cos directed down and up at the precision of burst_trig_test_reference, library-ran: no. S: both precision cutoffs decline.
// shares: burst_trig_test_corpus constructs dyadic arguments near multiples of pi/2 and across binades. Binary::to_hex, from_hex_ctx and add_ctx retrieve the reference pair. burst_test_contains uses Binary::compare.
test "rational rotations enclose both directed MPFR results" {
  let mut checked = 0
  for value in burst_trig_test_corpus() {
    let work = burst_test_work(value.precision())
    for cosine in [false, true] {
      if binary_trig_tapered_bounds(value, cosine, work) is Some(bounds) {
        let reference = burst_trig_test_reference(value, cosine, work).unwrap()
        assert_true(burst_test_contains(bounds, reference))
        checked += 1
      }
    }
  }
  assert_true(checked > 350)
  let x = Binary::one_raw(precision=8)
  assert_true(binary_trig_tapered_bounds(x, false, 191) is None)
  assert_true(binary_trig_tapered_bounds(x, false, 8355) is None)
}

///|
/// For x = a/2^s in (0,1] the first term after 1 is exact. Later
/// terms decrease by a factor at least two. Each floor thus leaves
/// a deficit below two. After the first vanished term, each alternating
/// tail including that term has magnitude below two.
fn trig_forward_reference(
  a : Int32,
  s : Int32,
  bits : Int32,
) -> (BigInt, BigInt, BigInt) {
  let mut term = BigInt::from_int(1) << bits
  let mut cos = term
  let mut sin = BigInt::from_int(0)
  let mut n = 0
  while term > BigInt::from_int(0) {
    n += 1
    term = ((term * BigInt::from_int(a)) >> s) / BigInt::from_int(n)
    match n % 4 {
      0 => cos = cos + term
      1 => sin = sin + term
      2 => cos = cos - term
      _ => sin = sin - term
    }
  }
  (cos, sin, BigInt::from_int(2 * n + 2))
}

///|
// oracle: B
// source: forward Taylor sums of the full angle with 64 extra bits, before and after rotation. Include vanished powers, borrow across zero, a denominator pair larger than a word of 32 bits and a partial block.
// shares: series_big and sites_coeff convert the arguments and observed integers only. The reference has no table, rotation or Horner blocks.
// primitives: core BigInt addition, subtraction, multiplication, division and shifts.
test "tapered sine and cosine contain forward Taylor sums" {
  for f in [256, 640, 1536, 2176, 4096, 8448] {
    let bits = f + 64
    for (a, s) in [(15, 8), (1, 9), (15, 20), (1, 32), (1, f - 1)] {
      let x = BigInt::from_int(a) << (f - s)
      let (c, t, err) = binary_trig_tapered(
        sites_coeff(x),
        f,
        s - (32 - a.clz()),
      )
      let (cos, sin, radius) = trig_forward_reference(a, s, bits)
      for (got, expected) in [(c, cos), (t, sin)] {
        let e = BigInt::from_int(err)
        assert_true((series_big(got) - e) << 64 <= expected - radius)
        assert_true((series_big(got) + e) << 64 >= expected + radius)
      }
    }
    let (cos, sin, radius) = trig_forward_reference(13, 4, bits)
    let value = Binary::make_coeff(Coeff::from_uint64(13UL), -4, 4)
    for cosine in [false, true] {
      let (low, high) = binary_trig_tapered_bounds(
        value,
        cosine,
        Int32::min(8354, f - 32),
      ).unwrap()
      let reference = if cosine { cos } else { sin }
      assert_true(
        series_big(low.coefficient_()) << (bits + low.exponent2()) <=
        reference - radius,
      )
      assert_true(
        series_big(high.coefficient_()) << (bits + high.exponent2()) >=
        reference + radius,
      )
    }
  }
}
