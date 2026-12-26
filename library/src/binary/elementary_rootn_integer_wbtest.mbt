// `binary_rootn_integer_root` (the integer root of `rootn`: a `Double` estimate for
// roots of up to 40 bits, halving and Newton above) against
// `binary_floor_nth_root`, the bisection and Newton of the certified code that it
// replaces here, and against roots known by construction (`r^n`, `r^n - 1`,
// `r^n + 1`, with `r^n` computed by core `BigInt`).

///|
fn rn_coeff(value : @bigint.BigInt) -> Coeff {
  match Coeff::parse(value.to_string()) {
    Ok(coefficient) => coefficient
    Err(message) => abort(message)
  }
}

///|
fn rn_next(state : Ref[UInt64]) -> UInt64 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  x
}

///|
/// A root of `bits` bits: top bit set, random below, or all ones, or a power of two.
fn rn_root(state : Ref[UInt64], bits : Int32, shape : Int32) -> @bigint.BigInt {
  let one = @bigint.BigInt::from_int(1)
  match shape {
    1 => one.shl(bits) - one
    2 => one.shl(bits - 1)
    _ => {
      let mut value = one
      for _ in 1..<bits {
        value = value.shl(1) +
          @bigint.BigInt::from_int((rn_next(state) & 1UL).to_int())
      }
      value
    }
  }
}

///|
// oracle: A
// source: roots built from core BigInt powers: for r of the given bit lengths and n of 3 to 32, floor((r^n + d)^(1/n)) is r for d = 0 and d = 1 .. n, r - 1 for d = -1 (r >= 2), and the value is a perfect power exactly for d = 0 (hand-derived: r^n < r^n + d < (r + 1)^n for 0 < d <= n)
// shares: Coeff::parse reads the BigInt text (level A in coeff_regression_wbtest.mbt)
test "binary_rootn_integer_root of r^n and its neighbours" {
  let state = Ref(0x2545F4914F6CDD1DUL)
  let mut count = 0
  for n in 3..<=32 {
    for
      bits in [
        1, 2, 3, 20, 39, 40, 41, 42, 53, 54, 63, 64, 65, 113, 128, 129, 256, 600,
      ] {
      for shape in [0, 1, 2] {
        let r = rn_root(state, bits, shape)
        let power = r.pow(@bigint.BigInt::from_int(n))
        let (exact_root, exact_flag) = binary_rootn_integer_root(
          rn_coeff(power),
          n,
        )
        assert_eq(exact_root.to_string(), r.to_string())
        assert_true(exact_flag)
        for d in 1..<=n {
          let (root, flag) = binary_rootn_integer_root(
            rn_coeff(power + @bigint.BigInt::from_int(d)),
            n,
          )
          assert_eq(root.to_string(), r.to_string())
          assert_true(!flag)
          count += 1
        }
        if bits >= 2 {
          let (root, flag) = binary_rootn_integer_root(
            rn_coeff(power - @bigint.BigInt::from_int(1)),
            n,
          )
          assert_eq(
            root.to_string(),
            (r - @bigint.BigInt::from_int(1)).to_string(),
          )
          assert_true(!flag)
          count += 1
        }
      }
    }
  }
  assert_true(count > 10000)
}

///|
// oracle: E
// source: binary_floor_nth_root, the bisection (roots up to 64 bits) and Newton iteration it replaces here; exactness by one `pow_nat`
// underneath: the test "binary_rootn_integer_root of r^n and its neighbours" above (level A) on the perfect powers and their neighbours
// shares: Coeff::pow_nat
test "binary_rootn_integer_root equals binary_floor_nth_root on random radicands" {
  let state = Ref(0x9E3779B97F4A7C15UL)
  let mut differences = 0
  for n in 3..<=32 {
    for _ in 0..<60 {
      let bits = 1 + (rn_next(state) % 900UL).to_int()
      let value = rn_coeff(
        rn_root(state, bits, (rn_next(state) % 3UL).to_int()),
      )
      let (root, flag) = binary_rootn_integer_root(value, n)
      let old = binary_floor_nth_root(value, n)
      let old_flag = old.pow_nat(n.reinterpret_as_uint()).compare(value) == 0
      if root.compare(old) != 0 || flag != old_flag {
        println(
          "DIFFERENCE n=\{n} y=\{value} new \{root} \{flag} old \{old} \{old_flag}",
        )
        differences += 1
      }
    }
  }
  assert_eq(differences, 0)
}

///|
// oracle: A
// source: integer arithmetic at degree 9. 9 * 238609293 = 2147483637, so a leading bit at 1 gives 2147483647 for bits + 8 and a leading bit at 2 gives 2147483648. The reciprocal numerator at grid -238609294 has 2147483647 bits for exponent 0 and one more for exponent -1, even when the quotient fits.
// shares: nothing
test "rootn checks the Newton and reciprocal widths before allocation" {
  assert_true(binary_rootn_grid_fits(1, 1, 9, false, -238609293L))
  assert_false(binary_rootn_grid_fits(2, 2, 9, false, -238609293L))
  assert_true(binary_rootn_grid_fits(9, 0, 9, true, -238609294L))
  assert_false(binary_rootn_grid_fits(9, -1, 9, true, -238609294L))
}

///|
// oracle: A
// source: p=3 and e_min=-1. The nearest-even boundary below 1/2 is 7/16 on the subnormal grid and 15/32 on the unbounded grid. Cubing gives 343/4096 and 3375/32768. Both 3/32 and 1/11 lie strictly between them, and both 7/64 and 1/9 lie above them but below 1/8. The value rounds to 1/2 in all four cases. Only the second pair loses underflow after rounding.
// shares: Binary::make constructs inputs, to_string and to_testfloat_bits read the result
test "rootn rounds subnormals once and tests tininess on the unbounded grid" {
  for
    (c, e, degree, after) in [
      (3UL, -5, 3, 3),
      (11UL, 0, -3, 3),
      (7UL, -6, 3, 1),
      (9UL, 0, -3, 1),
    ] {
    for negative in [false, true] {
      let x = Binary::make(BinCoeff::from_uint64(c), e, 8, negative~)
      for tininess in [BeforeRounding, AfterRounding] {
        let context = BinaryContext::new(precision=3, e_max=2, tininess~)
        let (result, flags) = x.try_rootn_ctx(degree, context).unwrap()
        assert_eq(result.to_string(), if negative { "-1p-1" } else { "1p-1" })
        assert_eq(
          flags.to_testfloat_bits(),
          if tininess == BeforeRounding {
            3
          } else {
            after
          },
        )
      }
    }
  }
}
