///|
/// `acc = sum_{i < N} c_i r^i` on integers as in `elementary_fixed_rect_js.mbt`
/// (the `Coeff` form, which is also the JS form: read there for the recurrence
/// and the deficit bound), computed on limb arrays: each `c_(beta m + j) p_j` is
/// one `bin_limbs_product` added into the block array, and the Horner step
/// `floor(p_m Acc / 2^f)` is `fixed_limbs_mul_shift` in place (`p_m <= 2^f`, so
/// the result fits the limbs of `Acc`). The integers are those of the `Coeff`
/// form. Capacity: every `p_j <= 2^f` and every `c_i <= max c`, so a block is
/// below `m 2^(bits(max c) + f)` and `Acc` below `N 2^(bits(max c) + f)`
/// (each Horner step adds a block and removes part of the previous `Acc`).
fn rect_sum(
  coefficients : Array[Coeff],
  powers : Array[Coeff],
  plan : RectPlan,
  f : Int32,
) -> Coeff {
  let m = plan.block
  let mut coefficient_bits = 0
  for i in 0..<plan.terms {
    coefficient_bits = Int32::max(
      coefficient_bits,
      coefficients[i].bit_length(),
    )
  }
  let capacity = (coefficient_bits + f + bit_length_int(plan.terms) + 2 + 63) /
    64
  let power_limbs = powers.map(fn(power) { (power.bit_length() + 63) / 64 })
  let longest = (f + 1 + 63) / 64
  let block = FixedArray::make(capacity, 0UL)
  let acc = FixedArray::make(capacity, 0UL)
  let scratch = FixedArray::make(capacity + longest + 1, 0UL)
  let left = FixedArray::make(capacity, 0UL)
  let right = FixedArray::make(longest, 0UL)
  let mut acc_length = 0
  let mut beta = plan.blocks - 1
  while beta >= 0 {
    for i in 0..<capacity {
      block.unsafe_set(i, 0UL)
    }
    for j in 0..<m {
      let coefficient = coefficients[beta * m + j]
      let c_limbs = (coefficient.bit_length() + 63) / 64
      let p_limbs = power_limbs[j]
      for i in 0..<c_limbs {
        left.unsafe_set(i, bin_coeff_word(coefficient, i))
      }
      for i in 0..<p_limbs {
        right.unsafe_set(i, bin_coeff_word(powers[j], i))
      }
      if c_limbs > 0 && p_limbs > 0 {
        if c_limbs <= p_limbs {
          bin_limbs_product(scratch, 0, left, 0, c_limbs, right, 0, p_limbs)
        } else {
          bin_limbs_product(scratch, 0, right, 0, p_limbs, left, 0, c_limbs)
        }
        // the product is below 2^(bits c + bits p): the limbs past the capacity are zero
        fixed_limbs_add(
          block,
          scratch,
          Int32::min(c_limbs + p_limbs, capacity),
          capacity,
        )
      }
    }
    if beta < plan.blocks - 1 {
      let pm_limbs = power_limbs[m]
      for i in 0..<pm_limbs {
        right.unsafe_set(i, bin_coeff_word(powers[m], i))
      }
      if pm_limbs == 0 {
        // p_m = 0 (the power underflowed): the Horner term is 0
        for i in 0..<acc_length {
          acc.unsafe_set(i, 0UL)
        }
        acc_length = 0
      } else {
        acc_length = fixed_limbs_mul_shift(
          acc,
          acc_length,
          right,
          pm_limbs,
          scratch,
          f / 64,
          f % 64,
        )
      }
    }
    fixed_limbs_add(acc, block, capacity, capacity)
    acc_length = capacity
    while acc_length > 0 && acc.unsafe_get(acc_length - 1) == 0UL {
      acc_length -= 1
    }
    beta -= 1
  }
  bin_coeff_from_words(acc, Int32::max(acc_length, 1))
}
