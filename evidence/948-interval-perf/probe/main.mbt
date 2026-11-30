///|
extern "C" fn probe_instr() -> UInt64 = "probe_instr"

///|
extern "C" fn probe_allocs() -> UInt64 = "probe_allocs"

///|
extern "C" fn probe_bytes() -> UInt64 = "probe_bytes"

///|
let sink : Ref[Int] = { val: 0 }

///|
let base_instr : Ref[UInt64] = { val: 0UL }

///|
fn tg(i : @interval.Interval) -> Int {
  if i.is_empty() {
    1
  } else if i.is_entire() {
    2
  } else if i.is_singleton() {
    3
  } else {
    0
  }
}

///|
fn tgd(d : @interval.DecoratedInterval) -> Int {
  let dc = match d.decoration() {
    Ill => 10
    Trv => 20
    Def => 30
    Dac => 40
    Com => 50
  }
  if d.is_nai() { 100 } else { dc + tg(d.interval()) }
}

///|
fn tgc(c : @interval_checked.IntervalChecked) -> Int {
  if c.is_err() { 7 } else { 0 }
}

///|
fn tb_(b : Bool) -> Int {
  if b { 1 } else { 0 }
}

///|
fn want(f : String, name : String) -> Bool {
  if f == "" {
    true
  } else if f.has_prefix("=") {
    name == f.substring(start=1)
  } else {
    name.contains(f)
  }
}

///|
let cls_filter : Ref[String] = { val: "" }

///|
let reps : Ref[Int] = { val: 0 }

///|
fn emit(op : String, cls : String, p : Int32, f : () -> Int) -> Unit {
  if cls_filter.val != "" && cls != cls_filter.val {
    return
  }
  if reps.val > 0 {
    // profile mode: no output, only repeat the call
    for _ in 0..<reps.val {
      sink.val = sink.val + f()
    }
    return
  }
  let w0 = probe_instr()
  let mut acc = f()
  let w1 = probe_instr()
  let warm = w1 - w0
  let n = (30000000UL / (warm + 1UL)).to_int().min(30).max(1)
  let a0 = probe_allocs()
  let b0 = probe_bytes()
  let i0 = probe_instr()
  for _ in 0..<n {
    acc = acc + f()
  }
  let i1 = probe_instr()
  let a1 = probe_allocs()
  let b1 = probe_bytes()
  sink.val = sink.val + acc
  let ins = (i1 - i0) / n.to_uint64() - base_instr.val
  println(
    "\{op},\{cls},\{p},\{ins},\{(a1 - a0) / n.to_uint64()},\{(b1 - b0) / n.to_uint64()},\{warm},\{acc / n}",
  )
}

///|
fn cell(
  op : String,
  p : Int32,
  classes : Array[String],
  mk : (String) -> () -> Int,
) -> Unit {
  for c in classes {
    emit(op, c, p, mk(c))
  }
}

///|
fn cellp(
  op : String,
  p : Int32,
  pairs : Array[(String, String)],
  mk : (String, String) -> () -> Int,
) -> Unit {
  for pr in pairs {
    emit(op, pr.0 + "*" + pr.1, p, mk(pr.0, pr.1))
  }
}

///|
fn cellt(
  op : String,
  p : Int32,
  trip : Array[(String, String, String)],
  mk : (String, String, String) -> () -> Int,
) -> Unit {
  for t in trip {
    emit(op, t.0 + "*" + t.1 + "*" + t.2, p, mk(t.0, t.1, t.2))
  }
}

///|
fn mk_table(p : Int32) -> Map[String, @interval.Interval] {
  let ctx = @binary.BinaryContext::new(precision=p)
  let bi = fn(n : Int) { @binary.Binary::from_int(n, precision=p) }
  let sc = fn(x : @binary.Binary, k : Int) { x.scaleb_ctx(bi(k), ctx).0 }
  let s2 = bi(2).sqrt()
  let one = bi(1)
  let zero = @binary.Binary::zero(precision=p)
  let third = one.div(bi(3))
  let s73 = bi(7).div(bi(3))
  let two3 = bi(2).div(bi(3))
  let half = sc(one, -1)
  let inf = @binary.Binary::inf(precision=p)
  let ninf = @binary.Binary::inf(negative=true, precision=p)
  let iv = fn(lo, hi) { @interval.Interval::from_bounds(lo, hi, precision=p) }
  let pt = fn(x : @binary.Binary) { iv(x, x) }
  let up = fn(x : @binary.Binary) { x.add(sc(x, 3 - p.reinterpret_as_uint().to_int())) }
  let big = sc(s2, 30)
  let t : Map[String, @interval.Interval] = {}
  t["pt"] = pt(s2)
  t["thin"] = iv(s2, up(s2))
  t["wide"] = iv(third, s73)
  t["zero"] = iv(third.neg(), s2)
  t["neg"] = iv(s2.neg(), third.neg())
  t["unb"] = iv(one, inf)
  t["nunb"] = iv(ninf, zero)
  t["entire"] = iv(ninf, inf)
  t["empty"] = @interval.Interval::empty(precision=p)
  t["edge0"] = iv(sc(one, -1000), one)
  t["zlo"] = iv(zero, bi(2))
  t["zhi"] = iv(bi(-2), zero)
  t["near1"] = iv(one.sub(sc(one, -20)), one.add(sc(one, -20)))
  t["unit"] = iv(third, two3)
  t["edge1"] = iv(half, one)
  t["full"] = iv(one.neg(), one)
  t["out"] = iv(bi(3).div(bi(2)), bi(3))
  t["ge1"] = iv(bi(3).div(bi(2)), bi(3))
  t["e1"] = iv(one, bi(2))
  t["below"] = iv(half, two3)
  t["large"] = iv(big, up(big))
  t["huge"] = pt(sc(s2, 1000))
  t["tinyp"] = pt(sc(s2, -1000))
  t["ovf"] = iv(sc(one, 33), sc(one, 34))
  t["unf"] = iv(sc(one, 34).neg(), sc(one, 33).neg())
  t["edgem1"] = iv(one.neg(), third)
  t["int3"] = pt(bi(3))
  t["half"] = pt(half)
  t
}

///|
fn digits(n : Int) -> String {
  let sb = StringBuilder::new()
  let pat = "31415926535897932384626433832795028841971693993751"
  for i in 0..<n {
    sb.write_char(Char::from_int(pat[i % 50].to_int()))
  }
  sb.to_string()
}

///|
fn run_misc(p : Int32, tb : Map[String, @interval.Interval], f : String) -> Unit {
  let nd = (p.to_double() * 0.30103).to_int() + 5
  let nh = p.to_int() / 4 + 2
  let d1 = digits(nd)
  let strs : Array[(String, String)] = [
    ("short", "[0.1,0.2]"), ("long", "[0." + d1 + ",1." + d1 + "]"),
    ("long_pt", "[0." + d1 + "]"), ("hex", "[0x1.8p3,0x1.8p4]"),
    ("hexlong", "[0x1." + String::make(nh, '5') + "p-3,0x1." + String::make(nh, 'a') + "p-2]"),
    ("mr", "3.56?1"), ("mrlong", "0." + d1 + "?5"), ("ray", "[1,]"), ("entire", "[entire]"),
    ("empty", "[]"), ("expo", "[1.5e300,2.5e300]"), ("bad", "[1,"),
  ]
  for kind in ["from_string", "from_exact_string", "dec.from_string"] {
    if want(f, kind) {
      for s in strs {
        let txt = if kind == "dec.from_string" && s.0 != "bad" { s.1 + "_com" } else { s.1 }
        let g = fn() {
          if kind == "from_string" {
            match @interval.Interval::from_string(txt, precision=p) {
              Ok(i) => tg(i)
              Err(_) => 9
            }
          } else if kind == "from_exact_string" {
            match @interval.Interval::from_exact_string(txt, precision=p) {
              Ok(i) => tg(i)
              Err(_) => 9
            }
          } else {
            match @interval.DecoratedInterval::from_string(txt, precision=p) {
              Ok(i) => tgd(i)
              Err(_) => 9
            }
          }
        }
        emit(kind, s.0, p, g)
      }
    }
  }
  let wlo = tb["wide"].lower_bound()
  let whi = tb["wide"].upper_bound()
  let zlo = tb["zero"].lower_bound()
  let zhi = tb["zero"].upper_bound()
  let ctxp = @binary.BinaryContext::new(precision=p)
  let tiny = @binary.Binary::from_int(1, precision=p).scaleb_ctx(@binary.Binary::from_int(-p.to_int() - 5, precision=p), ctxp).0
  let inf = @binary.Binary::inf(precision=p)
  if want(f, "from_double") {
    emit("from_double", "0.1", p, fn() { tg(@interval.Interval::from_double(0.1, precision=p)) })
    emit("try_from_double", "nan", p, fn() { tb_(okr(@interval.Interval::try_from_double(0.0 / 0.0, precision=p))) })
    emit("try_from_double", "inf", p, fn() { tb_(okr(@interval.Interval::try_from_double(1.0 / 0.0, precision=p))) })
    emit("from_float", "0.1", p, fn() { tg(@interval.Interval::from_float(0.1, precision=p)) })
    emit("from_int", "3", p, fn() { tg(@interval.Interval::from_int(3, precision=p)) })
    emit("from_coefficient", "u64", p, fn() { tg(@interval.Interval::from_coefficient(@binary.BinCoeff::from_uint64(123456789012345UL), precision=p)) })
    emit("try_from_double", "0.1", p, fn() { tb_(okr(@interval.Interval::try_from_double(0.1, precision=p))) })
    emit("empty", "-", p, fn() { tg(@interval.Interval::empty(precision=p)) })
    emit("entire", "-", p, fn() { tg(@interval.Interval::entire(precision=p)) })
    emit("IntervalContext::new", "-", p, fn() { @interval.IntervalContext::new(precision=p).precision().to_int() })
  }
  if want(f, "from_bounds") {
    for pr in [("wide", wlo, whi), ("zero", zlo, zhi), ("pt", wlo, wlo), ("unb", wlo, inf), ("reversed", whi, wlo)] {
      if pr.0 != "reversed" { emit("from_bounds", pr.0, p, fn() { tg(@interval.Interval::from_bounds(pr.1, pr.2, precision=p)) }) }
      emit("try_from_bounds", pr.0, p, fn() { tb_(okr(@interval.Interval::try_from_bounds(pr.1, pr.2, precision=p))) })
    }
  }
  if want(f, "from_midpoint_radius") {
    for pr in [("mid_rad", wlo, tiny), ("rad_zero", wlo, @binary.Binary::zero(precision=p)), ("rad_big", wlo, whi), ("rad_inf", wlo, inf)] {
      if pr.0 != "rad_inf" { emit("from_midpoint_radius", pr.0, p, fn() { tg(@interval.Interval::from_midpoint_radius(pr.1, pr.2, precision=p)) }) }
      emit("try_from_midpoint_radius", pr.0, p, fn() { tb_(okr(@interval.Interval::try_from_midpoint_radius(pr.1, pr.2, precision=p))) })
    }
  }
  if want(f, "exact") {
    emit("exact", "wlo", p, fn() { tg(@interval.Interval::exact(wlo, precision=p)) })
    emit("exact", "wlo(p/2)", p, fn() { tg(@interval.Interval::exact(wlo, precision=p / 2 + 1)) })
    emit("try_exact", "wlo", p, fn() { tb_(okr(@interval.Interval::try_exact(wlo, precision=p))) })
  }
}

///|
fn parse_ints(s : String) -> Array[Int32] {
  let r : Array[Int32] = []
  for part in s.split(",") {
    let mut v = 0
    for ch in part {
      v = v * 10 + (ch.to_int() - 48)
    }
    r.push(v)
  }
  r
}

///|
fn main {
  let args = @env.args()
  let f = if args.length() > 1 { args[1] } else { "" }
  let ps : Array[Int32] = if args.length() > 2 && args[2] != "" {
    parse_ints(args[2])
  } else {
    [24, 53, 113, 256, 1024, 8192]
  }
  let kind = if args.length() > 3 { args[3] } else { "" }
  if args.length() > 4 {
    reps.val = parse_ints(args[4])[0].to_int()
  }
  if args.length() > 5 {
    cls_filter.val = args[5]
  }
  // calibrate the harness overhead (closure call and loop) once
  let c0 = probe_instr()
  let mut a = 0
  let h = fn() { 0 }
  for _ in 0..<1000 {
    a = a + h()
  }
  let c1 = probe_instr()
  base_instr.val = (c1 - c0) / 1000UL
  sink.val = a
  println("# harness_base_instr \{base_instr.val}")
  println("op,class,p,instr,allocs,bytes,first_instr,tag")
  for p in ps {
    let tb = mk_table(p)
    if kind == "" || kind == "ivl" { run_ivl(p, tb, f) }
    if kind == "" || kind == "dec" { run_dec(p, tb, f) }
    if kind == "" || kind == "chk" { run_chk(p, tb, f) }
    if kind == "" || kind == "misc" { run_misc(p, tb, f) }
  }
}

///|
fn okr(r : Result[@interval.Interval, @lf_arith.ArithmeticError]) -> Bool {
  r is Ok(_)
}
