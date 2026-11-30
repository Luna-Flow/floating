///|
// Divide-and-conquer conversion between `BigInt` and the base 10^9 units
// (`dec_coeff_from_bigint`, `dec_coeff_to_bigint`). The previous
// implementation (one division by 10^9 per unit, Horner by 10^9) is kept below
// as reference code.

///|
fn reference_from_bigint(magnitude : BigInt) -> (Array[UInt32], Int32) {
  if magnitude.is_zero() {
    return ([0U], 1)
  }
  let base = BigInt::from_int(dec_coeff_base)
  let units : Array[UInt32] = []
  let mut remaining = magnitude
  while !remaining.is_zero() {
    let quotient = remaining / base
    let remainder = remaining - quotient * base
    units.push(remainder.to_int().reinterpret_as_uint())
    remaining = quotient
  }
  (units, dec_coeff_get_digits(units, units.length()))
}

///|
fn reference_to_bigint(units : Array[UInt32], unit_len : Int32) -> BigInt {
  let mut acc = 0N
  let base = BigInt::from_int(dec_coeff_base)
  let mut index = unit_len - 1
  while true {
    acc = acc * base + BigInt::from_int(units[index].reinterpret_as_int())
    if index == 0 {
      break
    }
    index -= 1
  }
  acc
}

///|
fn radix_test_big(text : String) -> BigInt {
  @string.parse_bigint(text) catch {
    _ => abort("radix test: bad literal")
  }
}

///|
fn radix_test_digits(count : Int32, salt : Int32) -> String {
  // runs of nines, runs of zeros and pseudo-random digits, first digit nonzero
  let out = StringBuilder()
  let mut state = (salt * 7919 + 13).reinterpret_as_uint()
  for index in 0..<count {
    state = state * 1664525U + 1013904223U
    let mode = ((state >> 24) % 11U).reinterpret_as_int()
    let digit = if index == 0 {
      1 + ((state >> 16) % 9U).reinterpret_as_int()
    } else if mode == 0 {
      0
    } else if mode == 1 {
      9
    } else {
      ((state >> 16) % 10U).reinterpret_as_int()
    }
    out.write_char(Int32::unsafe_to_char(48 + digit))
  }
  out.to_string()
}

///|
fn radix_test_units_of(text : String) -> (Array[UInt32], Int32) {
  // a fresh little-endian unit array of the digits, by plain slicing (no BigInt)
  let count = (text.length() + dec_coeff_dpun - 1) / dec_coeff_dpun
  let units = Array::make(count, 0U)
  let mut end = text.length()
  for index in 0..<count {
    let start = Int32::max(0, end - dec_coeff_dpun)
    let mut unit = 0
    for position in start..<end {
      unit = unit * 10 + (text[position].to_int() - '0'.to_int())
    }
    units[index] = unit.reinterpret_as_uint()
    end = start
  }
  (units, count)
}

///|
// 2^1000 written out by Python (int.__str__), then read back both ways.
let radix_test_literal_0 : String = "107150860718626732094842504906000181056140481170553360744375038837035105112493612249319837" +
  "881569585812759467291755314682518714528569231404359845775746985748039345677748242309854210" +
  "746050623711418779541821530464749835819412673987675591655439460770629145711964776865421676" +
  "60429831652624386837205668069376"

///|
// 3^1500 written out by Python (int.__str__), then read back both ways.
let radix_test_literal_1 : String = "480708807711270178334184000638604248932424472449245148959345037175011432969217953586991762" +
  "658184771167227843759475785906069791540241718641663295748174832938810287105359731769795962" +
  "197319915208305146943747717746368078906944228823434059238004849016436177305966194046008970" +
  "261599869155013404931429752342726180705520458979112259712386721798394528029489512924153249" +
  "937054916029640468996872161793150112785891478313684472766415869159596262039504584930826391" +
  "542560824313900897078300639391270994391499769815896310282847347030981189770790022458358707" +
  "352581663051343657861148134308958091967123637418590528027527404525460181613158483833937697" +
  "20388551835786294645941781480734757813395139416102084849079404619569979968322432830001"

///|
// 7^4000 (3380 digits) written out by Python (int.__str__), then read back both ways.
let radix_test_literal_2 : String = "246694835101319738472068684918281917911905473779679455520629791367631655674425694725450508" +
  "753252336421208888920418691477507233153648641304808621415163825989565971907080523332248347" +
  "136051211430250280941461868208084554602732636661333107041821661802761071977382593437975212" +
  "818291780674000312755155183618881730511090727502438640063997245284477014260677196257805961" +
  "385488890282419405402851300694791641131073109160690941552243474260568068473058620096727166" +
  "628405701684873630903004336803024292553536587923629467487462630058834491217683041689313911" +
  "941183741418447710472614810897456127069847420591527065642240025813338113414945122838897550" +
  "316771917401652704089376484173315071385861657402812310804293913693880627765626294793957200" +
  "558800781267320131832725866287520731241758731477777386158959173437810359703047303729765324" +
  "418680763034745862177826654735258104302404561060496049869738430970918623934524848083090701" +
  "914286379649319076496626411260147368483124390690313053169771695766117860192233314302450972" +
  "905973794102724231483883187484420780757498647886141371176682093949864151252327413488772651" +
  "009471514279929484119537284742901223206560077754928974913876407378025430790285323679865009" +
  "671945839725564927439966486651390200958039060439068726738236541428435614844360973807743599" +
  "812599163658358439235110271089174882631605759207116782699513272423067827241073767432691532" +
  "053751861618167819704846871295391098042900747541206609545797821141683217923832098341810214" +
  "424710027358829491998623838888360143776294572589700463940062023971054720559959782530023025" +
  "008699253604918875188844637791787639096800362600803927126926614792021057044141291261718632" +
  "048399897803518531303573529881281382384483397721042722961750776966939172243734910754957772" +
  "205783536843945650409353557751255080610463652543273241482584747950806354001008429312865191" +
  "077004213950847674466790032207085383030379143656996291880809846406615280297662875501900443" +
  "495408234460066784433073805217391901549454529706167199034377833423967022896604775326311176" +
  "199396154195949515486165881459185068146991506320609382323246147786715700189307703465430539" +
  "119759794913008439513999105635697937470392656203248781252919118516065057563208743022039588" +
  "758988923616756943632489973326920032187602634073262431699747704982666150545475678604162943" +
  "864876465117059711573422859403819454877005325018930406819095950810338044814269931529799664" +
  "111241402609993766370159251487904943891122743941830745131594929351318172927227407478092432" +
  "374793883061618606451165361931391935138159426942059484366857456814193128712024563344753718" +
  "564889141487144812808746515323533291605504846935191374514239070923819379886919108416881980" +
  "954560689962935836007168710352357149116439651958941217301800994417721041548955726029400648" +
  "925189243341277487431111641911554674543402074128238422334688716637528997199959569536303257" +
  "378004040150034044539778961764147240631617969398427546478129675219193583841372876288680326" +
  "467944003572004566435153541036074870607656435072623518992535469827926564997398166191356933" +
  "653316850948223995986582088862863432064500267878479315621850308453414057218962126188758045" +
  "708676153181306539875353864872634746112305746125053895920807720634727902224214376715071689" +
  "882223021972762441961054329145135282627009966706003575606162114492392383762339772857293488" +
  "254453670283282549597428598265469524860400553867730400016563149566480135360865222216206801" +
  "811518899803117371828213160034333324449085122400001"

///|
// oracle: A
// source: 2^1000, 3^1500 and 7^4000 as printed by Python `int`; 10^k and 10^k - 1 by their digit strings
// shares: nothing (the digit strings are sliced into units by radix_test_units_of; core BigInt prints the result)
test "radix conversion: literals and powers of ten round trip through both directions" {
  for text in [radix_test_literal_0, radix_test_literal_1, radix_test_literal_2] {
    let value = radix_test_big(text)
    let (units, _) = dec_coeff_from_bigint(value)
    let rebuilt = dec_coeff_from_unit_accumulator(units, units.length())
    assert_eq(rebuilt.to_string(), text)
    let (source, count) = radix_test_units_of(text)
    assert_eq(dec_coeff_to_bigint(source, unit_len=count).to_string(), text)
  }
  for
    exponent in [
      0, 1, 8, 9, 10, 17, 18, 19, 26, 27, 71, 72, 73, 143, 144, 145, 1151, 1152,
      1153, 9000, 9001, 20000,
    ] {
    let power = "1" + "0".repeat(exponent)
    let nines = "9".repeat(exponent + 1)
    for text in [power, nines] {
      let (units, _) = dec_coeff_from_bigint(radix_test_big(text))
      let rebuilt = dec_coeff_from_unit_accumulator(units, units.length())
      assert_eq(rebuilt.to_string(), text)
      assert_eq(rebuilt.digits10(), text.length())
      let (source, count) = radix_test_units_of(text)
      assert_eq(dec_coeff_to_bigint(source, unit_len=count).to_string(), text)
    }
  }
}

///|
// oracle: B
// source: the previous quadratic conversions, kept as reference_from_bigint and reference_to_bigint, which agree with Python on the literals above
// primitives: core BigInt arithmetic and to_string/from_string (tested by core); dec_coeff_get_digits
// shares: dec_coeff_get_digits
// underneath: A (the literals test above)
test "radix conversion: matches the quadratic reference on every digit count up to 400 and on large patterns" {
  let counts = Array::makei(400, fn(i) { i + 1 })
  for
    count in [
      450, 700, 1151, 1152, 1153, 1296, 1297, 2304, 2305, 4608, 5000, 9217,
    ] {
    counts.push(count)
  }
  for count in counts {
    for salt in 0..<3 {
      let text = radix_test_digits(count, salt)
      let value = radix_test_big(text)
      let (fast, fast_digits) = dec_coeff_from_bigint(value)
      let (slow, slow_digits) = reference_from_bigint(value)
      assert_eq(fast.length() >= slow.length(), true)
      assert_eq(fast_digits, slow_digits)
      for index in 0..<slow.length() {
        assert_eq(fast[index], slow[index])
      }
      for index in slow.length()..<fast.length() {
        assert_eq(fast[index], 0U)
      }
      let (source, units) = radix_test_units_of(text)
      assert_eq(
        dec_coeff_to_bigint(source, unit_len=units).compare(
          reference_to_bigint(source, units),
        ),
        0,
      )
    }
  }
}

///|
// oracle: A
// source: values written out (0, 1, 10^9 - 1, 10^9, 2^63, 10^18 + 7, 10^18 - 1 as decimal text)
// shares: nothing
test "radix conversion: zero, one unit, two units and the Small boundary" {
  for
    text in [
      "0", "1", "999999999", "1000000000", "1000000001", "9223372036854775808", "999999999999999999",
      "1000000000000000000", "1000000000000000007", "1000000000000000000000000000",
      "999999999999999999999999999",
    ] {
    let (units, _) = dec_coeff_from_bigint(radix_test_big(text))
    assert_eq(
      dec_coeff_from_unit_accumulator(units, units.length()).to_string(),
      text,
    )
    assert_eq(
      dec_coeff_from_bigint_repr(radix_test_big(text)).to_string(),
      text,
    )
    assert_eq(
      dec_coeff_to_bigint_repr(dec_coeff_from_bigint_repr(radix_test_big(text))).to_string(),
      text,
    )
  }
}

///|
fn radix_test_repeat(text : String, count : Int32) -> String {
  let out = StringBuilder()
  for _ in 0..<count {
    out.write_string(text)
  }
  out.to_string()
}

///|
// oracle: A
// source: values written out by construction (10^(9u) - 1 is 9u nines, 10^(9u) a one and 9u zeros), checked unit by unit
// shares: nothing
// kills: a level search that stops one level early or late (the test `2 (b - 1) >= bit_length`)
test "radix conversion: the level boundaries at 64 units times powers of two, by value" {
  for units in [1, 2, 4, 8, 16, 32, 63, 64, 65, 127, 128, 129, 256, 512, 1024] {
    let nines = radix_test_big(radix_test_repeat("9", units * dec_coeff_dpun))
    let mut expected_level = 0
    while 1 << expected_level < units {
      expected_level += 1
    }
    assert_eq(
      dec_coeff_radix_level(nines, [BigInt::from_int(dec_coeff_base)]),
      expected_level,
    )
    assert_eq(
      dec_coeff_radix_level(nines + 1N, [BigInt::from_int(dec_coeff_base)]),
      if 1 << expected_level == units {
        expected_level + 1
      } else {
        expected_level
      },
    )
    let (below, below_digits) = dec_coeff_from_bigint(nines)
    let width = if units <= 1 {
      1
    } else {
      let mut level = 0
      while 1 << level < units {
        level += 1
      }
      1 << level
    }
    assert_eq(below.length(), width)
    assert_eq(below_digits, units * dec_coeff_dpun)
    for index in 0..<units {
      assert_eq(below[index], 999999999U)
    }
    for index in units..<width {
      assert_eq(below[index], 0U)
    }
    let power = nines + 1N
    let (above, above_digits) = dec_coeff_from_bigint(power)
    let above_width = if units == width { 2 * width } else { width }
    assert_eq(above_digits, units * dec_coeff_dpun + 1)
    assert_eq(above[units], 1U)
    for index in 0..<units {
      assert_eq(above[index], 0U)
    }
    for index in (units + 1)..<above.length() {
      assert_eq(above[index], 0U)
    }
    assert_eq(above.length(), above_width)
  }
}

///|
// oracle: A
// source: the decimal text of the units written out by plain concatenation (the top unit unpadded, the others as nine digits)
// shares: nothing
// kills: an inverted odd-count branch of the join (units 9 to 17 reach the odd block of one unit at a nonzero offset, which reads a wrong neighbour instead of aborting)
test "radix conversion: odd and even unit counts of the join, by value" {
  // blocks at a nonzero offset first: a wrong branch reads a neighbour and
  // gives a wrong value instead of running off the array
  let wide = Array::makei(12, fn(i) {
    (i * 29999999 + 7 + i).reinterpret_as_uint()
  })
  for low in 2..<5 {
    for count in 1..<=7 {
      let out = StringBuilder()
      out.write_string(wide[low + count - 1].to_string())
      for index = low + count - 2; index >= low; index = index - 1 {
        let text = wide[index].to_string()
        out.write_string(radix_test_repeat("0", dec_coeff_dpun - text.length()))
        out.write_string(text)
      }
      assert_eq(
        dec_coeff_radix_join(wide, low, count, [
          BigInt::from_int(dec_coeff_base),
        ]).to_string(),
        out.to_string(),
      )
    }
  }
  for count in 1..<=33 {
    let units = Array::makei(count, fn(i) {
      (i * 29999999 + 7 + i).reinterpret_as_uint()
    })
    let out = StringBuilder()
    out.write_string(units[count - 1].to_string())
    for index = count - 2; index >= 0; index = index - 1 {
      let text = units[index].to_string()
      out.write_string(radix_test_repeat("0", dec_coeff_dpun - text.length()))
      out.write_string(text)
    }
    assert_eq(
      dec_coeff_to_bigint(units, unit_len=count).to_string(),
      out.to_string(),
    )
  }
}
