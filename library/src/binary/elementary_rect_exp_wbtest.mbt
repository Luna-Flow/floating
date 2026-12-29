///|
// oracle: A, S
// source: A: enclosure_rows_wbtest.mbt from tools/generate_enclosure_rows.py with GNU MPFR 4.2.2 exp directed down and up at work + 256 bits, library-ran: no. S: zero and out-of-window work decline.
// shares: burst_test_corpus constructs dyadic arguments. Binary::to_hex, from_hex_ctx and add_ctx retrieve the reference pair. burst_test_contains uses Binary::compare.
test "dyadic exp encloses both directed MPFR results" {
  let mut checked = 0
  for value in burst_test_corpus() {
    let work = burst_test_work(value.precision())
    if binary_exp_dyadic_bounds(value, work) is Some(bounds) {
      let reference = mpfr_enclosure("exp", value, work + 256)
      assert_true(burst_test_contains(bounds, reference))
      checked += 1
    }
  }
  assert_true(checked > 170)
  assert_true(binary_exp_dyadic_bounds(Binary::zero(), 576) is None)
  assert_true(
    binary_exp_dyadic_bounds(Binary::one_raw(precision=8), 8291) is None,
  )
}

///|
/// For x = a/2^s in (0, 5/4], use a forward series at a finer scale.
/// The first term is exact. From the second term on, the ratio is
/// at most 5/8, so each deficit is below 3. When a computed term
/// vanishes the tail including it is below 3/(1-5/8) = 8 units.
fn exp_forward_reference(
  a : Int32,
  s : Int32,
  bits : Int32,
) -> (BigInt, BigInt) {
  let mut term = BigInt::from_int(1) << bits
  let mut sum = term
  let mut n = 0
  while term > BigInt::from_int(0) {
    n += 1
    term = ((term * BigInt::from_int(a)) >> s) / BigInt::from_int(n)
    sum = sum + term
  }
  (sum, sum + BigInt::from_int(3 * n + 8))
}

///|
// oracle: B
// source: forward Taylor series of the unreduced argument at 64 extra bits. Include exact powers, vanished powers, partial last blocks, word boundaries and the largest table precision.
// shares: series_big and sites_coeff convert integer values at the boundaries. The reference has no log table, Horner blocks or common denominator.
// primitives: core BigInt multiplication, division, addition and shifts.
test "tapered exponential covers forward sums before and after reduction" {
  for f in [256, 640, 1536, 2176, 8320] {
    for (a, s) in [(15, 8), (1, 9), (15, 20), (1, 32), (1, f - 1)] {
      let x = BigInt::from_int(a) << (f - s)
      let (sum, err) = binary_exp_tapered(sites_coeff(x), f, s - (32 - a.clz()))
      let (lo, hi) = exp_forward_reference(a, s, f + 64)
      assert_true(series_big(sum) << 64 <= lo)
      assert_true((series_big(sum) + BigInt::from_int(err)) << 64 >= hi)
    }
    let value = Binary::make_coeff(Coeff::from_uint64(5UL), -2, 3)
    let (low, high) = binary_exp_dyadic_bounds(value, f - 30).unwrap()
    let bits = f + 64
    let (lo, hi) = exp_forward_reference(5, 2, bits)
    assert_true(
      series_big(low.coefficient_()) << (bits + low.exponent2()) <= lo,
    )
    assert_true(
      series_big(high.coefficient_()) << (bits + high.exponent2()) >= hi,
    )
  }
}

///|
// oracle: B
// source: ln(1+2^-k) from the alternating series with 64 extra bits. The exact product of every optional factor is built independently, including the carry into the eighth limb.
// shares: series_big converts the observed coefficient and table row only.
// primitives: ln_table_alternating uses core BigInt, independent of the table generator and binary_log_factor.
test "extra logarithm rows and the full dyadic product" {
  let one = BigInt::from_int(1)
  let mut product = one << 18
  for k in 10..<=32 {
    let (lo, hi) = ln_table_alternating(1, k, 8384)
    assert_true(lo >> 64 == hi >> 64)
    let row = FixedArray::make(130, 0UL)
    binary_log_row_add(row, k + 11)
    assert_true(series_big(bin_coeff_from_words(row, 130)) == lo >> 64)
    product = (product << k) + product
  }
  let logs = FixedArray::make(130, 0UL)
  let (factor, shift) = binary_log_factor(logs, 8, 64, 512, (1 << 23) - 1)
  assert_eq(shift, 501)
  assert_true(series_big(factor) == product)
}
