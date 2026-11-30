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
fn unit_add_sub_units(state : Ref[UInt64], count : Int32, mode : Int32) -> Array[UInt32] {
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
test "unit add/sub equals the decNumber loop on carries, borrows, shifts and multipliers" {
  let state = Ref(0xD1B54A32D192ED03UL)
  let multipliers = [1, -1, 10, -10, 100, -1000, 100000000, -100000000, 0, 7, -7]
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
            let n = dec_coeff_unit_add_sub(a, alength, b, blength, bshift, acc_new, m)
            let o = unit_add_sub_reference(a, alength, b, blength, bshift, acc_old, m)
            if n != o || acc_new != acc_old {
              fail("unit add/sub differs: alength \\{alength} blength \\{blength} bshift \\{bshift} m \\{m}")
            }
            checked += 1
          }
        }
      }
    }
  }
  assert_true(checked > 3000)
}
