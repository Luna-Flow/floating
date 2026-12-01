///|
// Differential test of `dec_coeff_unit_add_sub` against its previous body (the
// decNumber `decUnitAddSub` loop with a range test and a signed carry quotient
// per unit), kept here unchanged as the reference. Compared in full: the
// returned length (negative for a negative result) and every unit of the
// accumulator.

///|
fn unit_add_sub_reference_quotient(carry : Int64) -> Int64 {
  let base = 1000000000L
  if carry >= 0L {
    carry / base
  } else {
    -((-carry + base - 1L) / base)
  }
}

///|
fn unit_add_sub_reference(
  a : Array[UInt32],
  alength : Int32,
  b : Array[UInt32],
  blength : Int32,
  bshift : Int32,
  c : Array[UInt32],
  m : Int32,
) -> Int32 {
  guard alength >= 1 else {
    abort("dec_coeff_unit_add_sub expects alength >= 1")
  }
  guard blength >= 1 else {
    abort("dec_coeff_unit_add_sub expects blength >= 1")
  }
  guard bshift >= 0 else { abort("dec_coeff_unit_add_sub expects bshift >= 0") }

  let mut carry = 0L
  let mut max_c = alength
  let mut min_c = blength
  let mut a_index = 0
  let mut b_index = 0
  let mut c_index = 0

  if bshift != 0 {
    min_c += bshift
    dec_coeff_ensure_length(c, bshift)
    while c_index < bshift {
      c[c_index] = if a_index < alength { a[a_index] } else { 0U }
      a_index += 1
      c_index += 1
    }
  }
  if min_c > max_c {
    let hold = min_c
    min_c = max_c
    max_c = hold
  }
  dec_coeff_ensure_length(c, max_c + 1)

  while c_index < min_c {
    carry += a[a_index].to_int64()
    a_index += 1
    carry += b[b_index].to_int64() * m.to_int64()
    b_index += 1
    if carry >= 0L && carry < 1000000000L {
      c[c_index] = carry.to_int().reinterpret_as_uint()
      carry = 0L
    } else {
      let next = unit_add_sub_reference_quotient(carry)
      c[c_index] = (carry - next * 1000000000L).to_int().reinterpret_as_uint()
      carry = next
    }
    c_index += 1
  }

  while c_index < max_c {
    if a_index < alength {
      carry += a[a_index].to_int64()
      a_index += 1
    } else {
      carry += b[b_index].to_int64() * m.to_int64()
      b_index += 1
    }
    if carry >= 0L && carry < 1000000000L {
      c[c_index] = carry.to_int().reinterpret_as_uint()
      carry = 0L
    } else {
      let next = unit_add_sub_reference_quotient(carry)
      c[c_index] = (carry - next * 1000000000L).to_int().reinterpret_as_uint()
      carry = next
    }
    c_index += 1
  }

  if carry == 0L {
    return c_index
  }
  if carry > 0L {
    c[c_index] = carry.to_int().reinterpret_as_uint()
    return c_index + 1
  }

  let mut add = 1
  let mut complement_index = 0
  while complement_index < max_c {
    add = dec_coeff_base - 1 + add - c[complement_index].reinterpret_as_int()
    if add <= dec_coeff_base - 1 {
      c[complement_index] = add.reinterpret_as_uint()
      add = 0
    } else {
      c[complement_index] = 0U
      add = 1
    }
    complement_index += 1
  }
  let mut written = max_c
  let upper = add.to_int64() - carry - 1L
  if upper != 0L {
    c[written] = upper.to_int().reinterpret_as_uint()
    written += 1
  }
  -written
}

///|
fn unit_add_sub_next(state : Ref[UInt64]) -> UInt64 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  x
}

///|
fn unit_add_sub_units(
  state : Ref[UInt64],
  count : Int32,
  mode : Int32,
) -> Array[UInt32] {
  let units : Array[UInt32] = []
  for _ in 0..<count {
    let r = unit_add_sub_next(state)
    // all-ones units (carries), zero units, random units
    let value = match (r % 7UL).to_int() {
      0 | 1 => 999999999U
      2 => 0U
      3 => 1U
      _ => (unit_add_sub_next(state) % 1000000000UL).to_uint()
    }
    units.push(if mode == 1 && value == 0U { 5U } else { value })
  }
  units
}

///|
// oracle: E
// source: the previous body of dec_coeff_unit_add_sub (the decNumber decUnitAddSub port) copied into this file, compared in full (returned length and every unit)
// shares: dec_coeff_unit_add_sub is the code under test; the reference shares nothing
// underneath: the previous body has level A oracles on these inputs: the hand-derived carry and borrow cases of coeff_kernel_wbtest.mbt (decimal decNumber-style unit add/sub) and the add rows of the official decTest corpus (gate stage DECIMAL_GDA)
test "unit add/sub equals the decNumber loop on carries, borrows, shifts and multipliers" {
  let state = Ref(0xD1B54A32D192ED03UL)
  let multipliers = [
    1, -1, 10, -10, 100, -1000, 100000000, -100000000, 0, 7, -7,
  ]
  let mut checked = 0
  for alength in [1, 2, 3, 4, 7, 12] {
    for blength in [1, 2, 3, 5, 9, 12] {
      for bshift in [0, 1, 2, 5] {
        for m in multipliers {
          for _ in 0..<3 {
            let a = unit_add_sub_units(state, alength, 0)
            let b = unit_add_sub_units(state, blength, 0)
            let acc_new : Array[UInt32] = []
            let acc_old : Array[UInt32] = []
            let n = dec_coeff_unit_add_sub(
              a, alength, b, blength, bshift, acc_new, m,
            )
            let o = unit_add_sub_reference(
              a, alength, b, blength, bshift, acc_old, m,
            )
            if n != o || acc_new != acc_old {
              fail(
                "unit add/sub differs: alength \{alength} blength \{blength} bshift \{bshift} m \{m}",
              )
            }
            checked += 1
          }
        }
      }
    }
  }
  assert_true(checked > 3000)
}

///|
// oracle: A
// source: by hand, units of 9 digits least significant first: 999999999999999999 + 1 = 1000000000000000000 (units [999999999, 999999999] + [1] = [0, 0, 1], length 3); 1000000000000000000 - 1 = 999999999999999999 (units [999999999, 999999999, 0], length 3: the units written, the top one zero); 1 - 1000000000 = -999999999 (units [999999999, 0], length -2: negative, two units written); 123456789 + 10 * 987654321 = 9999999999 (multiplier 10: [123456789] + 10 * [987654321] = [999999999, 9], length 2)
// shares: nothing
test "unit add/sub carries, borrows and a multiplier, written out" {
  let acc1 : Array[UInt32] = []
  let len1 = dec_coeff_unit_add_sub(
    [999999999U, 999999999U],
    2,
    [1U],
    1,
    0,
    acc1,
    1,
  )
  assert_eq(len1, 3)
  assert_eq(acc1[0], 0U)
  assert_eq(acc1[1], 0U)
  assert_eq(acc1[2], 1U)
  let acc2 : Array[UInt32] = []
  let len2 = dec_coeff_unit_add_sub([0U, 0U, 1U], 3, [1U], 1, 0, acc2, -1)
  // the length counts the units written: the top unit is zero
  assert_eq(len2, 3)
  assert_eq(acc2[0], 999999999U)
  assert_eq(acc2[1], 999999999U)
  assert_eq(acc2[2], 0U)
  let acc3 : Array[UInt32] = []
  let len3 = dec_coeff_unit_add_sub([1U], 1, [0U, 1U], 2, 0, acc3, -1)
  // negative: the units hold the magnitude, the length counts the units written
  assert_eq(len3, -2)
  assert_eq(acc3[0], 999999999U)
  assert_eq(acc3[1], 0U)
  let acc4 : Array[UInt32] = []
  let len4 = dec_coeff_unit_add_sub(
    [123456789U],
    1,
    [987654321U],
    1,
    0,
    acc4,
    10,
  )
  assert_eq(len4, 2)
  assert_eq(acc4[0], 999999999U)
  assert_eq(acc4[1], 9U)
}

///|
fn unit_add_sub_value(units : Array[UInt32], count : Int32) -> BigInt {
  let base = BigInt::from_int(1000000000)
  let mut value = 0N
  let mut index = count
  while index > 0 {
    index -= 1
    value = value * base + BigInt::from_int64(units[index].to_int64())
  }
  value
}

///|
// oracle: B
// source: the value a + m * b * (10^9)^bshift formed in BigInt from the units and compared with the value of the written units (sign of the length for a negative result); the routes are the branch-free loop (non-negative multiplier, at most dec_coeff_branch_free_max_units units) and the range-tested signed loop (everything else), so the lengths run across the bound on both sides
// shares: nothing of dec_coeff_unit_add_sub; core BigInt multiplication and addition only
// primitives: BigInt::from_int64, +, * of moonbitlang/core (level A: the core test suite)
test "unit add/sub value equals the BigInt sum on both sides of the branch-free bound" {
  let state = Ref(0x9E3779B97F4A7C15UL)
  let base = BigInt::from_int(1000000000)
  let bound = dec_coeff_branch_free_max_units
  let mut checked = 0
  for alength in [1, 5, bound - 1, bound, bound + 1, bound + 4] {
    for blength in [1, 6, bound, bound + 1] {
      for bshift in [0, 1, 3] {
        for m in [1, 7, 100000000, 0, -1, -100000000] {
          for _ in 0..<4 {
            let a = unit_add_sub_units(state, alength, 0)
            let b = unit_add_sub_units(state, blength, 0)
            let acc : Array[UInt32] = []
            let n = dec_coeff_unit_add_sub(
              a, alength, b, blength, bshift, acc, m,
            )
            let mut shift = 1N
            for _ in 0..<bshift {
              shift = shift * base
            }
            let expected = unit_add_sub_value(a, alength) +
              BigInt::from_int(m) * unit_add_sub_value(b, blength) * shift
            let written = if n < 0 { -n } else { n }
            let got = unit_add_sub_value(acc, written)
            let signed = if n < 0 { 0N - got } else { got }
            if signed != expected {
              fail(
                "unit add/sub value differs: alength \{alength} blength \{blength} bshift \{bshift} m \{m}",
              )
            }
            checked += 1
          }
        }
      }
    }
  }
  assert_true(checked > 1000)
}

///|
// oracle: A
// source: the crossover stated in the pull request of issue 965 (measured cycles per call): the branch-free loop for a non-negative multiplier and at most 13 units (117 digits), the signed loop otherwise; the cells are written out
// shares: nothing
test "unit add/sub route: branch-free only for a non-negative multiplier up to 13 units" {
  assert_true(dec_coeff_uses_branch_free(1, 1))
  assert_true(dec_coeff_uses_branch_free(0, 12))
  assert_true(dec_coeff_uses_branch_free(100000000, 13))
  assert_true(!dec_coeff_uses_branch_free(1, 14))
  assert_true(!dec_coeff_uses_branch_free(1, 57))
  assert_true(!dec_coeff_uses_branch_free(-1, 1))
  assert_true(!dec_coeff_uses_branch_free(-100000000, 13))
  assert_true(!dec_coeff_uses_branch_free(-1, 14))
}
