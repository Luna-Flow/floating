///|
let rng : Ref[UInt64] = { val: 88172645463325252UL }

///|
fn next_u() -> UInt64 {
  let mut x = rng.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  rng.val = x
  x
}

///|
fn rint(n : Int) -> Int {
  (next_u() % n.to_uint64()).to_int()
}

///|
let max_exp : Ref[Int] = { val: 1000 }

///|
let bin_exps : Array[Int] = [
  0, 0, 0, 1, -1, 2, -2, 3, -3, 5, -5, 10, -10, 30, -30, 100, -100, 1000, -1000,
  100000, -100000, 600000000, -600000000, 1073741000, -1073741000,
]

///|
/// a random bound at precision p: special values, small integers, or a full mantissa at a random exponent
fn rnd_bin(p : Int32) -> @binary.Binary {
  let k = rint(20)
  let ctx = @binary.BinaryContext::new(precision=p)
  if k == 0 {
    @binary.Binary::zero(precision=p)
  } else if k == 1 {
    @binary.Binary::from_int(1, precision=p)
  } else if k == 2 {
    @binary.Binary::from_int(-1, precision=p)
  } else if k < 6 {
    @binary.Binary::from_int(rint(9) - 4, precision=p)
  } else {
    let m = @binary.Binary::from_double(
      (next_u() >> 11).to_double() / 9007199254740992.0 + 0.5,
      precision=p,
    )
    let third = @binary.Binary::from_int(rint(7) + 1, precision=p)
    let base = m.div(third)
    let mut e = bin_exps[rint(bin_exps.length())]
    while e.abs() > max_exp.val {
      e = bin_exps[rint(bin_exps.length())]
    }
    let v = base.scaleb_ctx(@binary.Binary::from_int(e, precision=p), ctx).0
    if rint(2) == 0 { v.neg() } else { v }
  }
}

///|
fn inf_of(p : Int32, neg : Bool) -> @binary.Binary {
  @binary.Binary::inf(negative=neg, precision=p)
}

///|
/// a random pair (new, old) of the same interval
fn rnd_pair(p : Int32) -> (@interval.Interval, @interval_old.Interval) {
  let kind = rint(24)
  if kind == 0 {
    return (@interval.Interval::empty(precision=p), @interval_old.Interval::empty(precision=p))
  }
  if kind == 1 {
    return (@interval.Interval::entire(precision=p), @interval_old.Interval::entire(precision=p))
  }
  let mut a = rnd_bin(p)
  let mut b = if kind < 6 { a } else if kind < 9 { a.add(a.scaleb_ctx(@binary.Binary::from_int(2 - p, precision=p), @binary.BinaryContext::new(precision=p)).0) } else { rnd_bin(p) }
  if kind == 22 { a = inf_of(p, true) }
  if kind == 23 { b = inf_of(p, false) }
  if a.compare(b) > 0 {
    let t = a
    a = b
    b = t
  }
  if a.is_infinite() && !a.is_sign_minus() {
    a = inf_of(p, true)
  }
  if b.is_infinite() && b.is_sign_minus() {
    b = inf_of(p, false)
  }
  (@interval.Interval::from_bounds(a, b, precision=p), @interval_old.Interval::from_bounds(a, b, precision=p))
}

///|
fn show_n(x : @interval.Interval) -> String {
  x.to_exact_string() + "@" + x.precision().to_string()
}

///|
fn show_o(x : @interval_old.Interval) -> String {
  x.to_exact_string() + "@" + x.precision().to_string()
}

///|
let errs : Ref[Int] = { val: 0 }

///|
let diffs : Ref[Int] = { val: 0 }

///|
let total : Ref[Int] = { val: 0 }

///|
let cur_op : Ref[String] = { val: "" }

///|
let op_diffs : Ref[Int] = { val: 0 }

///|
fn report(inputs : String, n : String, o : String) -> Unit {
  total.val = total.val + 1
  if n != o {
    diffs.val = diffs.val + 1
    op_diffs.val = op_diffs.val + 1
    if op_diffs.val <= 3 {
      println("DIFF \{cur_op.val} \{inputs}\n  new \{n}\n  old \{o}")
    }
  }
}

///|
fn res_n(r : Result[@interval.Interval, @lf_arith.ArithmeticError]) -> String {
  match r {
    Ok(v) => "ok " + show_n(v)
    Err(e) => {
      errs.val = errs.val + 1
      "err " + e.message
    }
  }
}

///|
fn res_o(r : Result[@interval_old.Interval, @lf_arith.ArithmeticError]) -> String {
  match r {
    Ok(v) => "ok " + show_o(v)
    Err(e) => "err " + e.message
  }
}

///|
fn main {
  let args = @env.args()
  let f = if args.length() > 1 { args[1] } else { "" }
  let cases = if args.length() > 2 { parse_int(args[2]) } else { 200 }
  let seed = if args.length() > 3 { parse_int(args[3]) } else { 1 }
  if args.length() > 4 {
    max_exp.val = parse_int(args[4])
  }
  rng.val = rng.val + seed.to_uint64() * 7919UL
  let ps : Array[Int32] = [2, 5, 24, 53, 62, 63, 64, 65, 113, 256]
  run_ops(f, cases, ps)
  println("TOTAL \{total.val} DIFFS \{diffs.val} ERR-RESULTS \{errs.val}")
}

///|
fn parse_int(s : String) -> Int {
  let mut v = 0
  for ch in s {
    v = v * 10 + (ch.to_int() - 48)
  }
  v
}
