///|
// oracle: A
// source: GNU MPFR 4.2.2 via gmpy2 with the exact dyadic endpoints. Sine increases on each arc and cosine changes direction only at zero. Round the smaller image down and the larger up at 53 bits, including the exact maximum of one for the crossing box. The library supplied no reference value.
// shares: narrow_box constructs the dyadics and narrow_check compares the values and endpoint precision labels using Binary::identical.
test "directed circular hulls at and across the inner index cutoff" {
  for
    (left, right, sn, cs) in [
      (
        "-0x3p-1",
        "0x3p-1",
        ("-0x1feb7a9b2c6d8bp-53", "0x1feb7a9b2c6d8bp-53"),
        ("0x121bd54fc5f9a7p-56", "0x1p0"),
      ),
      (
        "0x17ffffffffffffp-52",
        "0x3p-1",
        ("0xff5bd4d9636c5p-52", "0x1feb7a9b2c6d8bp-53"),
        ("0x121bd54fc5f9a7p-56", "0x2437aa9f8bf37p-53"),
      ),
      (
        "-0x18000000000001p-52",
        "-0x3p-1",
        ("-0x7fadea6cb1b63p-51", "-0xff5bd4d9636c5p-52"),
        ("0x121bd54fc5f997p-56", "0x2437aa9f8bf35p-53"),
      ),
      (
        "0x3p-1",
        "0x18000000000001p-52",
        ("0xff5bd4d9636c5p-52", "0x7fadea6cb1b63p-51"),
        ("0x121bd54fc5f997p-56", "0x2437aa9f8bf35p-53"),
      ),
    ] {
    let box = narrow_box(53, left, right)
    narrow_check(box.try_sin().unwrap(), 53, sn)
    narrow_check(box.try_cos().unwrap(), 53, cs)
  }
}

///|
// oracle: A
// source: GNU MPFR 4.2.2 via gmpy2 exp at precision 128 with RoundDown on the left endpoint and RoundUp on the right. The library supplied no reference value.
// shares: narrow_box and narrow_check for dyadic conversion and exact comparison.
test "a 128-bit exponential hull with a finer narrow anchor" {
  let box = narrow_box(128, "0xbfffffffffffffffffffffffffffffffp-127", "0x3p-1")
  narrow_check(
    box.try_exp().unwrap(),
    128,
    (
      "0x11ed3fe64fc54157db9196350fa7790fp-122", "0x8f69ff327e2a0abedc8cb1a87d3bc87bp-125",
    ),
  )
}
