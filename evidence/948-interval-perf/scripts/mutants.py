import os
import subprocess,shutil,sys
W=os.environ["W"]
D=W+"/library/src/interval/"
M=[
 ("R5-swap-rounding","algebraic_reverse.mbt",
  "  let rounding = if upper {\n    @binary.BinaryRoundingMode::RoundTowardPositive\n  } else {\n    @binary.BinaryRoundingMode::RoundTowardNegative\n  }\n  match value.try_rootn_ctx",
  "  let rounding = if upper {\n    @binary.BinaryRoundingMode::RoundTowardNegative\n  } else {\n    @binary.BinaryRoundingMode::RoundTowardPositive\n  }\n  match value.try_rootn_ctx",
  "pown_rev: the roots of a point are the adjacent floats around the real root"),
 ("R1-cache-ignores-s","trig_reverse.mbt","        entry.1.compare(s) == 0 {","        true {",
  "sin_rev and cos_rev: each end is the directed rounding of its own arcsine"),
 ("R6-ceil-for-floor","power_trigonometric.mbt","trig_quotient_round(value.lo_, pi.lo_, pi.hi_, upper=false, ceil=true)","trig_quotient_round(value.lo_, pi.lo_, pi.hi_, upper=false, ceil=false)",
  "trig_critical_indices: the quarter-turn range of integer boxes"),
 ("R2-wrong-y-corner","elementary_composed.mbt","let y_low = if xl.compare(one) >= 0 { yl } else { yh }","let y_low = if xl.compare(one) >= 0 { yl } else { yl }",
  "pow: the corner that holds each extreme, by sign class of the exponent"),
 ("R3-cache-ignores-w","pow_reverse.mbt","if e.0 == kind && e.3 == w && pow_key_same(e.1, e.2, a, b) {","if e.0 == kind && pow_key_same(e.1, e.2, a, b) {",
  "PowCache: one computation per key"),
 ("R3-rung-ignores-w","trig_reverse.mbt","    if rung.0 == w {","    if true {",
  "rev_end_enclosure: one enclosure per working precision, narrower at the next"),
 ("R7-no-new-decade","interval_text.mbt","      exponent += 1\n","      exponent += 0\n",
  "decimal_text_cut: truncation, rounding away, carry and a new decade"),
]
for name,f,old,new,test in M:
    p=D+f
    src=open(p).read()
    if old not in src:
        print(name,"PATTERN NOT FOUND"); continue
    open(p,"w").write(src.replace(old,new,1))
    try:
        r=subprocess.run(["moon","test","--target","native","-p","Luna-Flow/floating/interval","-F",test],cwd=W,capture_output=True,text=True)
        out=r.stdout+r.stderr
        last=[l for l in out.split("\n") if "Total tests" in l]
        print(name,"->",last[-1] if last else out[-300:], "| killed" if (r.returncode!=0) else "| SURVIVED")
    finally:
        open(p,"w").write(src)
