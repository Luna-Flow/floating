import re
#!/usr/bin/env python3
"""Generates ws/src/probe/ops.mbt: the grid of the interval probe (operation x class)."""
ALL8 = "pt thin wide zero neg unb entire empty".split()
EXP = ALL8 + ["nunb", "ovf", "unf"]
TRIG = ALL8 + ["large", "huge"]
POS = "pt thin wide zlo neg unb empty edge0 near1 zero entire".split()
LOG1P = POS + ["edgem1"]
UNIT = "pt thin unit edge1 full out unb empty zero".split()
GE1 = "pt thin wide ge1 e1 below unb empty".split()
RND = ALL8 + ["large"]
SQR = ALL8 + ["huge"]
RECIP = ALL8 + ["zlo", "zhi"]

unary = []  # (name, expr, classes)
def U(name, classes, expr=None): unary.append((name, expr or "x.%s()" % name, classes))
for n in "exp exp2 exp10 expm1 sinh cosh tanh".split(): U(n, EXP)
for n in "sin cos tan sinpi cospi tanpi".split(): U(n, TRIG)
for n in "atan asinh".split(): U(n, ALL8)
for n in "ln log2 log10 sqrt".split(): U(n, POS)
U("log1p", LOG1P)
for n in "asin acos atanh".split(): U(n, UNIT)
U("acosh", GE1)
U("sqr", SQR); U("recip", RECIP); U("neg", ALL8); U("abs", ALL8)
for n in "floor ceil trunc round_ties_to_even round_ties_to_away sign".split(): U(n, RND)
for n in "abs_rev sqr_rev cos_rev cosh_rev".split(): U(n, "pt thin wide unit zero neg empty unb".split())
for n in "sin_rev tan_rev".split(): U(n, "pt thin wide unit zero neg empty unb".split())
U("sin_rev(x=wide)", "pt thin wide unit zero neg".split(), "x.sin_rev(x=XW)")
U("cos_rev(x=wide)", "pt thin wide unit zero neg".split(), "x.cos_rev(x=XW)")
U("tan_rev(x=wide)", "pt thin wide unit zero neg".split(), "x.tan_rev(x=XW)")
U("abs_rev(x=wide)", "pt thin wide unit zero neg".split(), "x.abs_rev(x=XW)")
U("sqr_rev(x=wide)", "pt thin wide unit zero neg".split(), "x.sqr_rev(x=XW)")
U("cosh_rev(x=wide)", "pt thin wide unit zero neg".split(), "x.cosh_rev(x=XW)")
for n in (2, 3, 7, -3, 100):
    U("pown(%d)" % n, SQR, "x.pown(%d)" % n)
    U("pown_rev(%d)" % n, "pt thin wide unit zero neg empty unb".split(), "x.pown_rev(%d)" % n)
for n in (2, 3, 5): U("rootn(%d)" % n, POS, "x.rootn(%d)" % n)
U("pown_rev(3,x=wide)", "pt thin wide unit zero neg".split(), "x.pown_rev(3, x=XW)")
# plain-only unary queries returning something else
queries = [
 ("midpoint", "x.midpoint().is_zero()"), ("radius", "x.radius().is_zero()"), ("width", "x.width().is_zero()"),
 ("magnitude", "x.magnitude().is_zero()"), ("mignitude", "x.mignitude().is_zero()"),
 ("lower_bound", "x.lower_bound().is_zero()"), ("upper_bound", "x.upper_bound().is_zero()"),
 ("normalized", "x.normalized().is_empty()"), ("is_singleton", "x.is_singleton()"), ("is_entire", "x.is_entire()"),
 ("is_common_interval", "x.is_common_interval()"), ("is_empty", "x.is_empty()"),
 ("is_member(0)", "x.is_member(@binary.Binary::zero(precision=P))"),
 ("to_string", "x.to_string().length() > 0"), ("to_exact_string", "x.to_exact_string().length() > 0"),
 ("to_midpoint_radius_string", "x.to_midpoint_radius_string().length() > 0"),

 ("with_precision(24)", "x.with_precision(24).is_empty()"), ("with_precision(2p)", "x.with_precision(P * 2).is_empty()"),
 ("midpoint_ctx", "x.midpoint_ctx(@interval.IntervalContext::new(precision=P)).0.is_zero()"),
 ("apply_ctx(p)", "x.apply_ctx(@interval.IntervalContext::new(precision=P)).0.is_empty()"),
 ("apply_ctx(binary64)", "x.apply_ctx(@interval.IntervalContext::binary64()).0.is_empty()"),
 ("pow_int_checked(3)", "okr(x.pow_int_checked(3, @lf_arith.ArithmeticContext::new(P)))"),
 ("pow_nat_checked(100)", "okr(x.pow_nat_checked(100U, @lf_arith.ArithmeticContext::new(P)))"),
("try_sin", "okr(x.try_sin())"), ("try_exp", "okr(x.try_exp())"), ("try_ln", "okr(x.try_ln())"),
 ("try_rootn(3)", "okr(x.try_rootn(3))"), ("try_atan", "okr(x.try_atan())"),
]
qclasses = "pt thin wide zero unb entire empty huge".split()
dec_queries = ["is_nai", "is_empty", "is_entire", "is_singleton", "is_common_interval"]

PAIR_ARITH = [("pt","pt"),("thin","thin"),("wide","wide"),("wide","neg"),("neg","wide"),("neg","neg"),
 ("zero","wide"),("wide","zero"),("zero","neg"),("neg","zero"),("zero","zero"),("pt","wide"),("wide","pt"),
 ("pt","zero"),("unb","wide"),("entire","wide"),("wide","entire"),("unb","zero"),("empty","wide"),("wide","empty"),
 ("huge","wide"),("huge","tinyp"),("wide","tinyp"),("pt","huge")]
PAIR_DIV = PAIR_ARITH + [("wide","zlo"),("wide","zhi"),("pt","zlo"),("zlo","zlo")]
PAIR_SUB = [("pt","pt"),("thin","thin"),("wide","wide"),("zero","wide"),("neg","wide"),("zero","zero"),("unb","wide"),
 ("entire","entire"),("empty","wide"),("pt","wide"),("huge","tinyp")]
PAIR_ATAN2 = PAIR_SUB + [("wide","neg"),("neg","zero"),("neg","neg"),("wide","zero"),("zero","neg"),("pt","zero")]
PAIR_POW = [("pt","int3"),("wide","int3"),("neg","int3"),("zero","int3"),("wide","half"),("pt","pt"),("wide","wide"),
 ("thin","thin"),("zlo","wide"),("unb","wide"),("empty","wide"),("wide","unb"),("near1","huge"),("edge0","wide"),("pt","entire")]
PAIR_REV = [("pt","pt"),("thin","thin"),("wide","wide"),("zero","wide"),("neg","wide"),("zero","zero"),("wide","zero"),
 ("unb","wide"),("empty","wide"),("wide","empty"),("unit","wide"),("wide","unit"),("pt","unit"),("wide","entire"),("huge","wide")]
binary = []
def B(name, pairs, expr=None): binary.append((name, expr or "a.%s(b)" % name, pairs))
for n in "add sub mul".split(): B(n, PAIR_ARITH)
B("div", PAIR_DIV)
for n in "hypot pow min max convex_hull intersection cancel_plus cancel_minus".split(): B(n, PAIR_SUB if n != "pow" else PAIR_POW)
B("atan2", PAIR_ATAN2)
for n in "equal not_equal subset interior less strict_less precedes strict_precedes disjoint identical".split(): B(n, PAIR_SUB)
B("overlap", PAIR_SUB, "a.overlap(b) == a.overlap(a)")
for n in "mul_rev pow_rev1 pow_rev2 atan2_rev1 atan2_rev2".split():
    B(n, PAIR_REV)
    B(n + "(x=wide)", PAIR_REV[:8], "a.%s(b, x=XW)" % n)
B("mul_rev_to_pair", PAIR_REV, "a.mul_rev_to_pair(b).0")
B("try_pow", PAIR_POW, "a.try_pow(b)")
B("try_hypot", PAIR_SUB, "a.try_hypot(b)")
B("try_atan2", PAIR_ATAN2, "a.try_atan2(b)")
triples = [("pt","pt","pt"),("wide","wide","wide"),("zero","zero","wide"),("neg","wide","zero"),("thin","thin","thin"),
 ("unb","wide","wide"),("empty","wide","wide"),("huge","wide","tinyp"),("wide","wide","huge"),("wide","wide","tinyp")]

out = []
w = out.append
w("// generated by gen.py; do not edit\n")
def tagfn(kind):
    return {"I": "tg", "D": "tgd", "C": "tgc"}[kind]
def types(kind):
    return {"I": "@interval.Interval", "D": "@interval.DecoratedInterval", "C": "@interval_checked.IntervalChecked"}[kind]
def lift(kind, name):
    return {"I": "T.%s" % name, "D": "T.%s" % name, "C": "T.%s" % name}[kind]

# one function per kind, taking the filter and precision
for kind, label in (("I", "ivl"), ("D", "dec"), ("C", "chk")):
    T = types(kind)
    w("///|\nfn run_%s(p : Int32, tb : Map[String, @interval.Interval], f : String) -> Unit {\n" % label)
    w("  let g = fn(n : String) -> %s { %s }\n" % (T, {"I": "tb[n]", "D": "@interval.DecoratedInterval::new(tb[n])", "C": "@interval_checked.IntervalChecked::ok(tb[n])"}[kind]))
    w("  let xw = g(\"wide\")\n")
    pre = {"I": "", "D": "dec.", "C": "ck."}[kind]
    tg = tagfn(kind)
    for name, expr, classes in unary:
        if kind == "C" and name not in ("sqr","recip","neg","exp","sin","ln","sqrt","pown(3)","tan","atan","pown(100)","sin_rev","pown_rev(3)"): continue
        e = expr.replace("XW", "xw")
        w("  if want(f, \"%s%s\") { cell(\"%s%s\", p, %s, fn(c) { let x = g(c)\n    %s(%s) }) }\n" % (pre, name, pre, name, "[" + ",".join('"%s"' % c for c in classes) + "]", tg, e))
    if kind == "I":
        for name, expr in queries:
            e = expr.replace("P", "p")
            w("  if want(f, \"%s\") { cell(\"%s\", p, %s, fn(c) { let x = g(c)\n    tb_(%s) }) }\n" % (name, name, "[" + ",".join('"%s"' % c for c in qclasses) + "]", e))
    if kind == "D":
        for q in dec_queries:
            w("  if want(f, \"dec.%s\") { cell(\"dec.%s\", p, [%s], fn(c) { let x = g(c)\n    tb_(x.%s()) }) }\n" % (q, q, ",".join('"%s"' % c for c in qclasses), q))
        w("  if want(f, \"dec.decoration\") { cell(\"dec.decoration\", p, [%s], fn(c) { let x = g(c)\n    x.decoration().to_string().length() }) }\n" % ",".join('"%s"' % c for c in qclasses))
        for n in ("to_string", "to_exact_string", "to_midpoint_radius_string"):
            w("  if want(f, \"dec.%s\") { cell(\"dec.%s\", p, [%s], fn(c) { let x = g(c)\n    x.%s().length() }) }\n" % (n, n, ",".join('"%s"' % c for c in qclasses), n))
        w("  if want(f, \"dec.apply_ctx(p)\") { cell(\"dec.apply_ctx(p)\", p, [\"pt\",\"wide\",\"zero\",\"empty\"], fn(c) { let x = g(c)\n    tgd(x.apply_ctx(@interval.IntervalContext::new(precision=p)).0) }) }\n")
    for name, expr, pairs in binary:
        if kind == "C" and name not in ("add","sub","mul","div","hypot","atan2","pow","mul_rev","pow_rev1"): continue
        if kind == "D" and name.startswith("try_"): continue
        if kind != "I" and False: pass
        e = expr.replace("XW", "xw")
        if kind == "I" and name.startswith("try_"):
            w("  if want(f, \"%s\") { cellp(\"%s\", p, %s, fn(a, b) { let a = g(a)\n    let b = g(b)\n    tb_(okr(%s)) }) }\n" % (name, name, "[" + ",".join('("%s","%s")' % q for q in pairs) + "]", e))
            continue
        bool_ops = name in ("equal","not_equal","subset","interior","less","strict_less","precedes","strict_precedes","disjoint","overlap","identical")
        if bool_ops:
            w("  if want(f, \"%s%s\") { cellp(\"%s%s\", p, %s, fn(a, b) { let a = g(a)\n    let b = g(b)\n    tb_(%s) }) }\n" % (pre, name, pre, name, "[" + ",".join('("%s","%s")' % q for q in pairs) + "]", e))
        else:
            w("  if want(f, \"%s%s\") { cellp(\"%s%s\", p, %s, fn(a, b) { let a = g(a)\n    let b = g(b)\n    %s(%s) }) }\n" % (pre, name, pre, name, "[" + ",".join('("%s","%s")' % q for q in pairs) + "]", tg, e))
    # fma
    w("  if want(f, \"%sfma\") { cellt(\"%sfma\", p, %s, fn(a, b, c3) { let a = g(a)\n    let b = g(b)\n    let c3 = g(c3)\n    %s(a.fma(b, c3)) }) }\n" % (pre, pre, "[" + ",".join('("%s","%s","%s")' % q for q in triples) + "]", tg))
    w("}\n\n")
txt = "".join(out)
txt = re.sub(r"^    (.*) \}\) \}$", r"    fn() { \1 } }) }", txt, flags=re.M)
open("ws/src/probe/ops.mbt", "w").write(txt)
print(len(unary), len(binary), len(queries))
