///|
fn run_ops(f : String, cases : Int, ps : Array[Int32]) -> Unit {
  if f == "" || "sin_rev".contains(f) {
    cur_op.val = "sin_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c) + " " + show_n(x), show_n(c.sin_rev()), show_o(co.sin_rev()))
        report(show_n(c) + " x=" + show_n(x), show_n(c.sin_rev(x=x)), show_o(co.sin_rev(x=xo)))
      }
    }
    println("op sin_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "cos_rev".contains(f) {
    cur_op.val = "cos_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c) + " " + show_n(x), show_n(c.cos_rev()), show_o(co.cos_rev()))
        report(show_n(c) + " x=" + show_n(x), show_n(c.cos_rev(x=x)), show_o(co.cos_rev(x=xo)))
      }
    }
    println("op cos_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "tan_rev".contains(f) {
    cur_op.val = "tan_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c) + " " + show_n(x), show_n(c.tan_rev()), show_o(co.tan_rev()))
        report(show_n(c) + " x=" + show_n(x), show_n(c.tan_rev(x=x)), show_o(co.tan_rev(x=xo)))
      }
    }
    println("op tan_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "sqr_rev".contains(f) {
    cur_op.val = "sqr_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c) + " " + show_n(x), show_n(c.sqr_rev()), show_o(co.sqr_rev()))
        report(show_n(c) + " x=" + show_n(x), show_n(c.sqr_rev(x=x)), show_o(co.sqr_rev(x=xo)))
      }
    }
    println("op sqr_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "abs_rev".contains(f) {
    cur_op.val = "abs_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c) + " " + show_n(x), show_n(c.abs_rev()), show_o(co.abs_rev()))
        report(show_n(c) + " x=" + show_n(x), show_n(c.abs_rev(x=x)), show_o(co.abs_rev(x=xo)))
      }
    }
    println("op abs_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "cosh_rev".contains(f) {
    cur_op.val = "cosh_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c) + " " + show_n(x), show_n(c.cosh_rev()), show_o(co.cosh_rev()))
        report(show_n(c) + " x=" + show_n(x), show_n(c.cosh_rev(x=x)), show_o(co.cosh_rev(x=xo)))
      }
    }
    println("op cosh_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(3)".contains(f) {
    cur_op.val = "pown_rev(3)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(3)), show_o(co.pown_rev(3)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(3, x=x)), show_o(co.pown_rev(3, x=xo)))
      }
    }
    println("op pown_rev(3): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(4)".contains(f) {
    cur_op.val = "pown_rev(4)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(4)), show_o(co.pown_rev(4)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(4, x=x)), show_o(co.pown_rev(4, x=xo)))
      }
    }
    println("op pown_rev(4): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(5)".contains(f) {
    cur_op.val = "pown_rev(5)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(5)), show_o(co.pown_rev(5)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(5, x=x)), show_o(co.pown_rev(5, x=xo)))
      }
    }
    println("op pown_rev(5): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(-2)".contains(f) {
    cur_op.val = "pown_rev(-2)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(-2)), show_o(co.pown_rev(-2)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(-2, x=x)), show_o(co.pown_rev(-2, x=xo)))
      }
    }
    println("op pown_rev(-2): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(-3)".contains(f) {
    cur_op.val = "pown_rev(-3)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(-3)), show_o(co.pown_rev(-3)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(-3, x=x)), show_o(co.pown_rev(-3, x=xo)))
      }
    }
    println("op pown_rev(-3): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(-4)".contains(f) {
    cur_op.val = "pown_rev(-4)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(-4)), show_o(co.pown_rev(-4)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(-4, x=x)), show_o(co.pown_rev(-4, x=xo)))
      }
    }
    println("op pown_rev(-4): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(7)".contains(f) {
    cur_op.val = "pown_rev(7)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(7)), show_o(co.pown_rev(7)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(7, x=x)), show_o(co.pown_rev(7, x=xo)))
      }
    }
    println("op pown_rev(7): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(100)".contains(f) {
    cur_op.val = "pown_rev(100)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(100)), show_o(co.pown_rev(100)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(100, x=x)), show_o(co.pown_rev(100, x=xo)))
      }
    }
    println("op pown_rev(100): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(1)".contains(f) {
    cur_op.val = "pown_rev(1)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(1)), show_o(co.pown_rev(1)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(1, x=x)), show_o(co.pown_rev(1, x=xo)))
      }
    }
    println("op pown_rev(1): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(2)".contains(f) {
    cur_op.val = "pown_rev(2)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(2)), show_o(co.pown_rev(2)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(2, x=x)), show_o(co.pown_rev(2, x=xo)))
      }
    }
    println("op pown_rev(2): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(0)".contains(f) {
    cur_op.val = "pown_rev(0)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(0)), show_o(co.pown_rev(0)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(0, x=x)), show_o(co.pown_rev(0, x=xo)))
      }
    }
    println("op pown_rev(0): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(-1)".contains(f) {
    cur_op.val = "pown_rev(-1)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(-1)), show_o(co.pown_rev(-1)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(-1, x=x)), show_o(co.pown_rev(-1, x=xo)))
      }
    }
    println("op pown_rev(-1): diffs \{op_diffs.val}")
  }
  if f == "" || "pown_rev(-5)".contains(f) {
    cur_op.val = "pown_rev(-5)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(c), show_n(c.pown_rev(-5)), show_o(co.pown_rev(-5)))
        report(show_n(c) + " x=" + show_n(x), show_n(c.pown_rev(-5, x=x)), show_o(co.pown_rev(-5, x=xo)))
      }
    }
    println("op pown_rev(-5): diffs \{op_diffs.val}")
  }
  if f == "" || "rootn(2)".contains(f) {
    cur_op.val = "rootn(2)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.rootn(2)), show_o(co.rootn(2)))
      }
    }
    println("op rootn(2): diffs \{op_diffs.val}")
  }
  if f == "" || "rootn(3)".contains(f) {
    cur_op.val = "rootn(3)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.rootn(3)), show_o(co.rootn(3)))
      }
    }
    println("op rootn(3): diffs \{op_diffs.val}")
  }
  if f == "" || "rootn(5)".contains(f) {
    cur_op.val = "rootn(5)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.rootn(5)), show_o(co.rootn(5)))
      }
    }
    println("op rootn(5): diffs \{op_diffs.val}")
  }
  if f == "" || "rootn(-3)".contains(f) {
    cur_op.val = "rootn(-3)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.rootn(-3)), show_o(co.rootn(-3)))
      }
    }
    println("op rootn(-3): diffs \{op_diffs.val}")
  }
  if f == "" || "sin".contains(f) {
    cur_op.val = "sin"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.sin()), show_o(co.sin()))
      }
    }
    println("op sin: diffs \{op_diffs.val}")
  }
  if f == "" || "cos".contains(f) {
    cur_op.val = "cos"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.cos()), show_o(co.cos()))
      }
    }
    println("op cos: diffs \{op_diffs.val}")
  }
  if f == "" || "tan".contains(f) {
    cur_op.val = "tan"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.tan()), show_o(co.tan()))
      }
    }
    println("op tan: diffs \{op_diffs.val}")
  }
  if f == "" || "sinpi".contains(f) {
    cur_op.val = "sinpi"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.sinpi()), show_o(co.sinpi()))
      }
    }
    println("op sinpi: diffs \{op_diffs.val}")
  }
  if f == "" || "cospi".contains(f) {
    cur_op.val = "cospi"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.cospi()), show_o(co.cospi()))
      }
    }
    println("op cospi: diffs \{op_diffs.val}")
  }
  if f == "" || "tanpi".contains(f) {
    cur_op.val = "tanpi"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.tanpi()), show_o(co.tanpi()))
      }
    }
    println("op tanpi: diffs \{op_diffs.val}")
  }
  if f == "" || "exp".contains(f) {
    cur_op.val = "exp"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.exp()), show_o(co.exp()))
      }
    }
    println("op exp: diffs \{op_diffs.val}")
  }
  if f == "" || "ln".contains(f) {
    cur_op.val = "ln"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.ln()), show_o(co.ln()))
      }
    }
    println("op ln: diffs \{op_diffs.val}")
  }
  if f == "" || "atan".contains(f) {
    cur_op.val = "atan"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.atan()), show_o(co.atan()))
      }
    }
    println("op atan: diffs \{op_diffs.val}")
  }
  if f == "" || "asin".contains(f) {
    cur_op.val = "asin"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.asin()), show_o(co.asin()))
      }
    }
    println("op asin: diffs \{op_diffs.val}")
  }
  if f == "" || "sinh".contains(f) {
    cur_op.val = "sinh"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.sinh()), show_o(co.sinh()))
      }
    }
    println("op sinh: diffs \{op_diffs.val}")
  }
  if f == "" || "acosh".contains(f) {
    cur_op.val = "acosh"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.acosh()), show_o(co.acosh()))
      }
    }
    println("op acosh: diffs \{op_diffs.val}")
  }
  if f == "" || "expm1".contains(f) {
    cur_op.val = "expm1"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.expm1()), show_o(co.expm1()))
      }
    }
    println("op expm1: diffs \{op_diffs.val}")
  }
  if f == "" || "sqrt".contains(f) {
    cur_op.val = "sqrt"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.sqrt()), show_o(co.sqrt()))
      }
    }
    println("op sqrt: diffs \{op_diffs.val}")
  }
  if f == "" || "sqr".contains(f) {
    cur_op.val = "sqr"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.sqr()), show_o(co.sqr()))
      }
    }
    println("op sqr: diffs \{op_diffs.val}")
  }
  if f == "" || "recip".contains(f) {
    cur_op.val = "recip"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.recip()), show_o(co.recip()))
      }
    }
    println("op recip: diffs \{op_diffs.val}")
  }
  if f == "" || "neg".contains(f) {
    cur_op.val = "neg"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (c, co) = rnd_pair(p)
        report(show_n(c), show_n(c.neg()), show_o(co.neg()))
      }
    }
    println("op neg: diffs \{op_diffs.val}")
  }
  if f == "" || "pow".contains(f) {
    cur_op.val = "pow"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.pow(b)), show_o(ao.pow(bo)))
      }
    }
    println("op pow: diffs \{op_diffs.val}")
  }
  if f == "" || "mul".contains(f) {
    cur_op.val = "mul"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.mul(b)), show_o(ao.mul(bo)))
      }
    }
    println("op mul: diffs \{op_diffs.val}")
  }
  if f == "" || "div".contains(f) {
    cur_op.val = "div"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.div(b)), show_o(ao.div(bo)))
      }
    }
    println("op div: diffs \{op_diffs.val}")
  }
  if f == "" || "add".contains(f) {
    cur_op.val = "add"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.add(b)), show_o(ao.add(bo)))
      }
    }
    println("op add: diffs \{op_diffs.val}")
  }
  if f == "" || "sub".contains(f) {
    cur_op.val = "sub"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.sub(b)), show_o(ao.sub(bo)))
      }
    }
    println("op sub: diffs \{op_diffs.val}")
  }
  if f == "" || "hypot".contains(f) {
    cur_op.val = "hypot"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.hypot(b)), show_o(ao.hypot(bo)))
      }
    }
    println("op hypot: diffs \{op_diffs.val}")
  }
  if f == "" || "atan2".contains(f) {
    cur_op.val = "atan2"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.atan2(b)), show_o(ao.atan2(bo)))
      }
    }
    println("op atan2: diffs \{op_diffs.val}")
  }
  if f == "" || "pow_rev1".contains(f) {
    cur_op.val = "pow_rev1"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.pow_rev1(b)), show_o(ao.pow_rev1(bo)))
        report(show_n(a) + " " + show_n(b) + " x=" + show_n(x), show_n(a.pow_rev1(b, x=x)), show_o(ao.pow_rev1(bo, x=xo)))
      }
    }
    println("op pow_rev1: diffs \{op_diffs.val}")
  }
  if f == "" || "pow_rev2".contains(f) {
    cur_op.val = "pow_rev2"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.pow_rev2(b)), show_o(ao.pow_rev2(bo)))
        report(show_n(a) + " " + show_n(b) + " x=" + show_n(x), show_n(a.pow_rev2(b, x=x)), show_o(ao.pow_rev2(bo, x=xo)))
      }
    }
    println("op pow_rev2: diffs \{op_diffs.val}")
  }
  if f == "" || "atan2_rev1".contains(f) {
    cur_op.val = "atan2_rev1"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.atan2_rev1(b)), show_o(ao.atan2_rev1(bo)))
        report(show_n(a) + " " + show_n(b) + " x=" + show_n(x), show_n(a.atan2_rev1(b, x=x)), show_o(ao.atan2_rev1(bo, x=xo)))
      }
    }
    println("op atan2_rev1: diffs \{op_diffs.val}")
  }
  if f == "" || "atan2_rev2".contains(f) {
    cur_op.val = "atan2_rev2"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.atan2_rev2(b)), show_o(ao.atan2_rev2(bo)))
        report(show_n(a) + " " + show_n(b) + " x=" + show_n(x), show_n(a.atan2_rev2(b, x=x)), show_o(ao.atan2_rev2(bo, x=xo)))
      }
    }
    println("op atan2_rev2: diffs \{op_diffs.val}")
  }
  if f == "" || "mul_rev".contains(f) {
    cur_op.val = "mul_rev"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (x, xo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), show_n(a.mul_rev(b)), show_o(ao.mul_rev(bo)))
        report(show_n(a) + " " + show_n(b) + " x=" + show_n(x), show_n(a.mul_rev(b, x=x)), show_o(ao.mul_rev(bo, x=xo)))
      }
    }
    println("op mul_rev: diffs \{op_diffs.val}")
  }
  if f == "" || "try_pow".contains(f) {
    cur_op.val = "try_pow"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b), res_n(a.try_pow(b)), res_o(ao.try_pow(bo)))
      }
    }
    println("op try_pow: diffs \{op_diffs.val}")
  }
  if f == "" || "fma".contains(f) {
    cur_op.val = "fma"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        let (b, bo) = rnd_pair(p)
        let (c, co) = rnd_pair(p)
        report(show_n(a) + " " + show_n(b) + " " + show_n(c), show_n(a.fma(b, c)), show_o(ao.fma(bo, co)))
      }
    }
    println("op fma: diffs \{op_diffs.val}")
  }
  if f == "" || "pown(2)".contains(f) {
    cur_op.val = "pown(2)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        report(show_n(a), show_n(a.pown(2)), show_o(ao.pown(2)))
      }
    }
    println("op pown(2): diffs \{op_diffs.val}")
  }
  if f == "" || "pown(3)".contains(f) {
    cur_op.val = "pown(3)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        report(show_n(a), show_n(a.pown(3)), show_o(ao.pown(3)))
      }
    }
    println("op pown(3): diffs \{op_diffs.val}")
  }
  if f == "" || "pown(7)".contains(f) {
    cur_op.val = "pown(7)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        report(show_n(a), show_n(a.pown(7)), show_o(ao.pown(7)))
      }
    }
    println("op pown(7): diffs \{op_diffs.val}")
  }
  if f == "" || "pown(-3)".contains(f) {
    cur_op.val = "pown(-3)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        report(show_n(a), show_n(a.pown(-3)), show_o(ao.pown(-3)))
      }
    }
    println("op pown(-3): diffs \{op_diffs.val}")
  }
  if f == "" || "pown(100)".contains(f) {
    cur_op.val = "pown(100)"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        report(show_n(a), show_n(a.pown(100)), show_o(ao.pown(100)))
      }
    }
    println("op pown(100): diffs \{op_diffs.val}")
  }
  if f == "" || "to_string".contains(f) {
    cur_op.val = "to_string"
    op_diffs.val = 0
    for p in ps {
      for _ in 0..<cases {
        let (a, ao) = rnd_pair(p)
        report(show_n(a), a.to_string(), ao.to_string())
        report(show_n(a), a.to_midpoint_radius_string(), ao.to_midpoint_radius_string())
      }
    }
    println("op to_string: diffs \{op_diffs.val}")
  }
}
