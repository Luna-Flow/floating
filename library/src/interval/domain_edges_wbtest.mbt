///|
fn de_end(text : String) -> @binary.Binary {
  match text {
    "-inf" => neg_inf(53)
    "inf" => pos_inf(53)
    _ => @binary.Binary::from_hex(text, 53).unwrap()
  }
}

///|
/// A box `[lo, hi]` and its expected result: `None` is the empty interval.
fn de_box(lo : String, hi : String) -> Interval {
  Interval::from_bounds(de_end(lo), de_end(hi), precision=53)
}

///|
fn de_check(
  name : String,
  total : (Interval) -> Interval,
  try_form : ((Interval) -> Result[Interval, @def.ArithmeticError])?,
  cases : Array[(String, String, (String, String)?)],
) -> Unit raise {
  for c in cases {
    let (lo, hi, want) = c
    let x = de_box(lo, hi)
    let label = "\{name} [\{lo}, \{hi}]"
    let results = match try_form {
      Some(f) => [total(x), f(x).unwrap()]
      None => [total(x)]
    }
    for got in results {
      match want {
        None => assert_true(got.is_empty(), msg="\{label} must be empty")
        Some((wl, wh)) =>
          assert_true(
            got.identical(de_box(wl, wh)),
            msg="\{label} => \{wl}, \{wh}",
          )
      }
    }
  }
}

///|
// oracle: A
// source: the domains of IEEE 1788-2015 Table 10.5 (and the table of 9.1): ln, log2, log10 on (0, inf); sqrt on [0, inf); acosh on [1, inf); atanh on (-1, 1); asin and acos on [-1, 1]; recip on R without 0; rootn(x, q) on x >= 0 for even q > 0, on x > 0 for even q < 0, on R without 0 for odd q < 0; 10.4: the natural extension is the hull of the range over the points of the box in the domain (empty when there is none); the values at the domain edge are exact (ln 1 = 0, sqrt 0 = 0, acosh 1 = 0, rootn(0, 2) = 0, rootn(-1, 3) = -1) and pi/2 is 0x1.921fb54442d18469898cc51701b8p0, so its upward 53-bit rounding is 0x1.921fb54442d19p0
// shares: Binary::from_hex and Interval::from_bounds build the operands and the expected ends; Interval::identical compares
test "interval: a box whose upper end is the domain edge, and a box across it" {
  let zero = "0x0p0"
  let one = "0x1p0"
  let m_one = "-0x1p0"
  let two = "0x1p1"
  let m_two = "-0x1p1"
  let three = "0x1.8p1"
  let m_three = "-0x1.8p1"
  let half_pi_up = "0x1.921fb54442d19p0"
  let m_half_pi_up = "-0x1.921fb54442d19p0"
  for
    pair in [
      ("ln", fn(x : Interval) { x.ln() }, fn(x : Interval) { x.try_ln() }),
      ("log2", fn(x : Interval) { x.log2() }, fn(x : Interval) { x.try_log2() }),
      (
        "log10",
        fn(x : Interval) { x.log10() },
        fn(x : Interval) { x.try_log10() },
      ),
    ] {
    let (name, total, try_form) = pair
    de_check(name, total, Some(try_form), [
      (m_one, m_one, None),
      (m_one, zero, None),
      (zero, zero, None),
      (zero, one, Some(("-inf", zero))),
      (m_one, one, Some(("-inf", zero))),
    ])
  }
  de_check("log1p", fn(x) { x.log1p() }, Some(fn(x) { x.try_log1p() }), [
    (m_two, m_one, None),
    (m_one, m_one, None),
    (m_one, zero, Some(("-inf", zero))),
    (m_two, zero, Some(("-inf", zero))),
  ])
  de_check("sqrt", fn(x) { x.sqrt() }, None, [
    (m_one, m_one, None),
    (m_one, zero, Some((zero, zero))),
    (m_one, one, Some((zero, one))),
    (zero, zero, Some((zero, zero))),
  ])
  de_check("acosh", fn(x) { x.acosh() }, Some(fn(x) { x.try_acosh() }), [
    (zero, zero, None),
    (m_one, "0x1p-1", None),
    (zero, one, Some((zero, zero))),
    (one, one, Some((zero, zero))),
  ])
  de_check("atanh", fn(x) { x.atanh() }, Some(fn(x) { x.try_atanh() }), [
    (m_two, m_one, None),
    (m_one, m_one, None),
    (one, one, None),
    (one, two, None),
    (m_one, zero, Some(("-inf", zero))),
    (zero, one, Some((zero, "inf"))),
    (m_one, one, Some(("-inf", "inf"))),
  ])
  de_check("asin", fn(x) { x.asin() }, Some(fn(x) { x.try_asin() }), [
    (m_three, m_two, None),
    (two, three, None),
    (m_two, zero, Some((m_half_pi_up, zero))),
  ])
  de_check("acos", fn(x) { x.acos() }, Some(fn(x) { x.try_acos() }), [
    (m_three, m_two, None),
    (two, three, None),
    (zero, two, Some((zero, half_pi_up))),
  ])
  de_check("recip", fn(x) { x.recip() }, None, [
    (zero, zero, None),
    (m_one, zero, Some(("-inf", m_one))),
    (zero, one, Some((one, "inf"))),
    (m_one, one, Some(("-inf", "inf"))),
  ])
  de_check("rootn(2)", fn(x) { x.rootn(2) }, Some(fn(x) { x.try_rootn(2) }), [
    (m_one, m_one, None),
    (m_one, zero, Some((zero, zero))),
    (m_one, one, Some((zero, one))),
  ])
  de_check(
    "rootn(-2)",
    fn(x) { x.rootn(-2) },
    Some(fn(x) { x.try_rootn(-2) }),
    [
      (m_one, m_one, None),
      (m_one, zero, None),
      (zero, zero, None),
      (zero, one, Some((one, "inf"))),
    ],
  )
  de_check("rootn(3)", fn(x) { x.rootn(3) }, Some(fn(x) { x.try_rootn(3) }), [
    (m_one, zero, Some((m_one, zero))),
  ])
}
