///|
// Regression tests of #967: the certified elementary functions are no longer refused when the
// exponent range of the context passes 999,999 (the default context of precision 1000 has
// e_max = 10^6), and the exponentials split off the power of ten so that no binary exponent
// near the limit of the ball kernel is formed.
//
// Every value below comes from CPython decimal (libmpdec), run 2026-12-01 with `python3 -I`; none
// comes from the library.

///|
fn issue967_value(text : String) -> Decimal {
  pm1_exact(text)
}

///|
let issue967_exp1 : String = "2.718281828459045235360287471352662497757247093699959574966967627724076630353547594571382178525166427427466391932003059921817413596629043572900334295260595630738132328627943490763233829880753195251019011573834187930702154089149934884167509244761460668082264800168477411853742345442437107539077744992069551702761838606261331384583000752044933826560297606737113200709328709127443747047230696977209310141692836819025515108657463772111252389784425056953696770785449969967946864454905987931636889230098793127736178215424999229576351482208269895193668033182528869398496465105820939239829488793320362509443117301238197068416140397019837679320683282376464804295311802328782509819455815301756717361332069811250996181881593041690351598888519345807273866738589422879228499892086805825749279610484198444363463244968487560233624827041978623209002160990235304369941849146314093431738143640546253152096183690888707016768396424378140592714563549061303107208510383750510115747704171898610687396965521267154688957035035"

///|
let issue967_ln2 : String = "0.6931471805599453094172321214581765680755001343602552541206800094933936219696947156058633269964186875420014810205706857336855202357581305570326707516350759619307275708283714351903070386238916734711233501153644979552391204751726815749320651555247341395258829504530070953263666426541042391578149520437404303855008019441706416715186447128399681717845469570262716310645461502572074024816377733896385506952606683411372738737229289564935470257626520988596932019650585547647033067936544325476327449512504060694381471046899465062201677204245245296126879465461931651746813926725041038025462596568691441928716082938031727143677826548775664850856740776484514644399404614226031930967354025744460703080960850474866385231381816767514386674766478908814371419854942315199735488037516586127535291661000710535582498794147295092931138971559982056543928717000721808576102523688921324497138932037843935308877482597017155910708823683627589842589185353024363421436706118923678919237231467232172053401649256872747782344535348"

///|
let issue967_log10_3 : String = "0.4771212547196624372950279032551153092001288641906958648298656403052291527836611230429683556476163015104646927682520458935629691422252273512903437060715294099332429518531713574897852042954767991786525570688288214692323368606896382585002605879943936176127223211258208531884126499628115169008930384697554156248832753080302958225786294531534595443188056801479329965726149811426850554252059920597415521541129521368287841311273925785157915809439647249267605327721469381173052340777189279453474530468454543775851962171116415219051551390638135213468497982179164011583113768736145870495070421597376373783525340787962414290591055646547026745933746516696304289550052834322542789444580944467310949529243430403086339502406764294795552979260225270009486489445336222163777463708097836251361019984918772905235886959098532591354856163304066447231128411581171092727009052398196710949060217983384010212181922674139171420604516464173298150262819618569412265333955737949971279563966759538223089445553642420031247787360053"

///|
let issue967_exp_half : String = "1.648721270700128146848650787814163571653776100710148011575079311640661021194215608632776520056366643002866637756307797004671166975219609159840971452490059796929422659098403914719948464659489244896868905336418465720841066656859800088924981211712287375214972195511971609034091115619799869839960642655091754574626304483075194758258782625439931955712690076545322881476100957739788486181443265208203424170104718338591510630125661475533808252026061400972891959084050148915029440695633113776763800958480893295122472263556542654171757524108358697276592606615399767667602791615334471108288209526962579040493568545937895700765873284254090379105075427204373252220367024848354530232284647224626948615601399628457155493511823787995953393839630518930143663470973970745394992559999139325600238851775934264897003299660655233417317072150264163231538915542099197223531186607636417739109317180597584237434761501550460133383790072499112540204938297708362567407415066912334848459025310542186346129245516832438123233127623"

///|
// oracle: A
// source: CPython decimal (libmpdec), run 2026-12-01: exp(1), exp(0.5), ln(2) and log10(3) computed at 1300 digits and rounded once to 1000 digits (half-even, Emax 1000000); the constants issue967_exp1, issue967_exp_half, issue967_ln2 and issue967_log10_3 hold the 1000 digits
// shares: pm1_exact (Decimal::from_string), pm1_flags_text (flags to letters), exp_ctx, ln_ctx, log10_ctx and DecimalContext::new (the code under test)
test "issue 967: the default context of precision 1000 computes exp, ln and log10" {
  let ctx = DecimalContext::new(precision=1000)
  assert_eq(ctx.e_max, 1_000_000)
  let (e, _) = pm1_exact("1").exp_ctx(ctx)
  assert_eq(e.total_order_compare(issue967_value(issue967_exp1)), 0)
  let (h, _) = pm1_exact("0.5").exp_ctx(ctx)
  assert_eq(h.total_order_compare(issue967_value(issue967_exp_half)), 0)
  let (l, flags) = pm1_exact("2").ln_ctx(ctx)
  assert_eq(l.total_order_compare(issue967_value(issue967_ln2)), 0)
  assert_eq(pm1_flags_text(flags), "x")
  let (t, _) = pm1_exact("3").log10_ctx(ctx)
  assert_eq(t.total_order_compare(issue967_value(issue967_log10_3)), 0)
}

///|
// oracle: A
// source: CPython decimal (libmpdec), run 2026-12-01, Context(prec=34, Emax=999999999, Emin=-999999998, clamp=1): exp(2302585092) = 3.700764459467603397564318812161519E+999999999 (inexact), exp(2302585093) overflows to Infinity (inexact, overflow), exp(-2302585093) = 9.940633758257771368271908625163E-1000000001 (subnormal, inexact, underflow), exp(-3E+9) rounds to 0E-1000000031 (underflow), exp10(-999999999.5) = 3.1622776601683793319988935444327E-1000000000 (subnormal), exp2(3321928094.8) = 9.412420321215155353606307120865113E+999999999 and exp2(3321928095.5) overflows
// shares: pm1_exact (Decimal::from_string), pm1_flags_text (flags to letters), try_exp_ctx, try_exp2_ctx, try_exp10_ctx (the code under test)
test "issue 967: exp, exp2 and exp10 at e_max 999,999,999, just inside and outside the range" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999_999)
  let rows = [
    ("exp", "2302585092", "3.700764459467603397564318812161519E+999999999", "x"),
    ("exp", "2302585093", "Infinity", "xo"),
    ("exp", "-2302585093", "9.940633758257771368271908625163E-1000000001", "xu"),
    ("exp", "-3E+9", "0E-1000000031", "xu"),
    (
      "exp10", "-999999999.5", "3.1622776601683793319988935444327E-1000000000", "xu",
    ),
    (
      "exp2", "3321928094.8", "9.412420321215155353606307120865113E+999999999", "x",
    ),
    ("exp2", "3321928095.5", "Infinity", "xo"),
  ]
  for row in rows {
    let (op, x, want, want_flags) = row
    let a = pm1_exact(x)
    let result = match op {
      "exp" => a.try_exp_ctx(ctx)
      "exp2" => a.try_exp2_ctx(ctx)
      _ => a.try_exp10_ctx(ctx)
    }
    match result {
      Ok((value, flags)) => {
        assert_eq(value.total_order_compare(pm1_exact(want)), 0)
        assert_eq(pm1_flags_text(flags), want_flags)
      }
      Err(_) => fail("\{op}(\{x}) is not computed")
    }
  }
}

///|
// oracle: A
// source: CPython decimal (libmpdec), run 2026-12-01, Context(prec=34, Emax=999999999, Emin=-999999998, clamp=1): exp(2302585092)/2 = 1.850382229733801698782159406080760E+999999999 (sinh and cosh agree to 34 digits since e^-x is below 10^-1e9), exp(1234567.891) - 1 = 1.053407085650070741193595263534404E+536166
// shares: pm1_exact, pm1_flags_text, try_sinh_ctx, try_cosh_ctx, try_expm1_ctx (the code under test)
test "issue 967: sinh, cosh and expm1 of large arguments in a wide context" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999_999)
  let big = pm1_exact("2302585092")
  let half = pm1_exact("1.850382229733801698782159406080760E+999999999")
  assert_eq(big.sinh_ctx(ctx).0.total_order_compare(half), 0)
  assert_eq(big.cosh_ctx(ctx).0.total_order_compare(half), 0)
  let negative = pm1_exact("-2302585092").sinh_ctx(ctx).0
  assert_eq(negative.total_order_compare(half.neg()), 0)
  assert_eq(
    pm1_exact("1234567.891").expm1_ctx(ctx).0.total_order_compare(
      pm1_exact("1.053407085650070741193595263534404E+536166"),
    ),
    0,
  )
}

///|
// oracle: A
// source: CPython decimal (libmpdec), run 2026-12-01, Context(prec=34, Emax=999999999, Emin=-999999998, clamp=1): 3^2095903274.28 is below 10^(e_max + 1) (9.9E+999999999) and 3^-2095903339.17 is the least subnormal after rounding to nearest; the rows of exp_range_rows_wbtest.mbt carry the pow, compound and random rows
// shares: pm1_exact, pm1_flags_text, try_pow_ctx (the code under test)
test "issue 967: pow near the range limits does not wrap an Int32" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999_999)
  let (high, high_flags) = pm1_exact("3").pow_ctx(
    pm1_exact("2095903274.280236394361936394477247"),
    ctx,
  )
  assert_eq(
    high.total_order_compare(
      pm1_exact("9.900000000000000000000004118876786E+999999999"),
    ),
    0,
  )
  assert_eq(pm1_flags_text(high_flags), "x")
  let (low, low_flags) = pm1_exact("3").pow_ctx(
    pm1_exact("-2095903339.175631042912736778462582"),
    ctx,
  )
  assert_eq(low.total_order_compare(pm1_exact("1E-1000000031")), 0)
  assert_eq(pm1_flags_text(low_flags), "xu")
}

///|
// oracle: A
// source: arithmetic: e^3000000000 = 10^(1.30e9) exceeds 10^1000000000, the first power of ten above the largest finite number of the context (e_max 999,999,999), so sinh, cosh and expm1 overflow, sinh with the sign of the argument; 3000000000 is just under the coarse overflow bound 3 (e_max + 3) = 3,000,000,006, so it is decided by the split, not by the coarse shortcut, with |z| above 2^31 (the cancellation of z - k ln 10 loses 32 bits there, 96 are reserved)
// shares: pm1_exact, pm1_flags_text, try_sinh_ctx, try_cosh_ctx, try_expm1_ctx (the code under test)
test "issue 967: an argument just under the coarse overflow bound overflows through the split" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999_999)
  let x = pm1_exact("3000000000")
  let (s, sf) = x.sinh_ctx(ctx)
  assert_true(s.is_infinite() && !s.is_sign_minus())
  assert_eq(pm1_flags_text(sf), "xo")
  let (c, cf) = x.cosh_ctx(ctx)
  assert_true(c.is_infinite())
  assert_eq(pm1_flags_text(cf), "xo")
  let (m, mf) = x.expm1_ctx(ctx)
  assert_true(m.is_infinite())
  assert_eq(pm1_flags_text(mf), "xo")
  let (n, nf) = pm1_exact("-3000000000").sinh_ctx(ctx)
  assert_true(n.is_infinite() && n.is_sign_minus())
  assert_eq(pm1_flags_text(nf), "xo")
}

///|
// oracle: A
// source: CPython decimal (libmpdec), run 2026-12-01, Context(prec=34, Emax=999999, Emin=-999998, clamp=1), 600-digit power rounded once: 123.4^12345.6 = 3.470847705493501098719897598183279E+25818 and 1234.5^12345.6 = 2.053304667690827035987373930429325E+38166; the switch between the single-interval path and the split path is where `(|adjusted(base)| + 1) * 10^(adjusted(exponent) + 1)` reaches 400,000: 3 * 10^5 for 123.4 (single interval), 4 * 10^5 for 1234.5 (split), written out
// shares: pm1_exact, pm1_flags_text, decimal_power_scaled_applies (the switch), pow_ctx (the code under test)
test "issue 967: pow just below and just above the switch to the split path" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999)
  let y = pm1_exact("12345.6")
  assert_false(decimal_power_scaled_applies(pm1_exact("123.4"), y))
  assert_true(decimal_power_scaled_applies(pm1_exact("1234.5"), y))
  let (below, below_flags) = pm1_exact("123.4").pow_ctx(y, ctx)
  assert_eq(
    below.total_order_compare(
      pm1_exact("3.470847705493501098719897598183279E+25818"),
    ),
    0,
  )
  assert_eq(pm1_flags_text(below_flags), "x")
  let (above, above_flags) = pm1_exact("1234.5").pow_ctx(y, ctx)
  assert_eq(
    above.total_order_compare(
      pm1_exact("2.053304667690827035987373930429325E+38166"),
    ),
    0,
  )
  assert_eq(pm1_flags_text(above_flags), "x")
}

///|
fn issue967_shape_rows() -> Array[(String, String, String)] {
  [
    (
      "minus1", "30", "1.06864745815234621469904686507414016500244950054730549902229114921084529447871315325380576868015252065687637205566984277354776270239419400779e+13",
    ),
    (
      "sinh", "30", "5.34323729076223107349523427858258598081137447815736637821792202126261302771416368420243574359654843444629749195015183287423072885835265898618e+12",
    ),
    (
      "cosh", "30", "5.34323729076223107349523437215881566921312052731568861200498947084583991707296784833562194320497677212246622860654659486124689816558928109171e+12",
    ),
    (
      "minus1", "25.5", "1.18716009131169650965201023040233373526449091282754098342267442638097384414108824078431787894306908281049860964050133700541105452026704585084e+11",
    ),
    (
      "sinh", "25.5", "5.93580045660848254825962997882394524395216074087456083854947369344636940169196336253725706434122989238227344088744086716833435248956613184600e+10",
    ),
    (
      "cosh", "25.5", "5.93580045660848254826047232519939210869274838740084899567727057036336903971891904530592172508946093572271265551757250288577619271310432666237e+10",
    ),
  ]
}

///|
// oracle: A
// source: CPython decimal (libmpdec), run 2026-12-01, `python3 -I`, 400-digit context, each value computed by a series sum of e^x and e^-x at 700 digits (independent of libmpdec's exp, which a cross-check agrees with to the digits shown) and printed to 141 significant digits: exp(x) - 1, sinh(x) and cosh(x) for x = 30 and 25.5; at these arguments k = round(x / ln 10) is 13 and 11, so the factor bound is 10^-12 and 10^-10, far above the width of the enclosure at 200 bits (about 10^-58) and above the true correction e^-x (9.4e-14 and 8.4e-12) or e^-2x
// shares: pm1_exact (Decimal::from_string), decimal_scaled_exp_enclosure and decimal_certified_endpoints (the code under test), Decimal::compare (reads the result)
test "issue 967: the shaped enclosures contain the true value (sign of the correction factor)" {
  let ctx = DecimalContext::new(precision=34)
  let wide = DecimalContext::raw(34, -999_999_999, 999_999_999)
  for row in issue967_shape_rows() {
    let (name, x_text, truth) = row
    let shape = match name {
      "minus1" => Minus1
      "sinh" => HalfMinus
      _ => HalfPlus
    }
    let x = pm1_exact(x_text)
    let enclosure = decimal_scaled_exp_enclosure(
      fn(precision) { decimal_try_certified_ball(x, precision) },
      shape,
      name,
      ctx,
      200,
    )
    match enclosure {
      Ok((interval, k)) => {
        let (lower, upper) = decimal_certified_endpoints(interval, wide)
        guard lower is Some(lower) && upper is Some(upper) else {
          fail("\{name}(\{x_text}): no endpoints")
        }
        let shift = fn(d : Decimal) {
          d.with_finite_exponent(d.exponent10() + k.to_int())
        }
        let value = pm1_exact(truth)
        assert_true(
          shift(lower).compare(value) <= 0,
          msg="\{name}(\{x_text}): the lower end is above the true value",
        )
        assert_true(
          shift(upper).compare(value) >= 0,
          msg="\{name}(\{x_text}): the upper end is below the true value",
        )
      }
      Err(_) => fail("\{name}(\{x_text}): no enclosure")
    }
  }
}
