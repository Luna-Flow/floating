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

///|
/// The same balanced powers, Horner floors and final quotient as
/// `binary_exp_taylor_coeff`. When N! fits one word, generate N! / i! in
/// descending index order and add each row directly into the accumulator.
/// Write F = 2^f and r = a / F. Since p_j <= F r^j, at every block
/// Acc_beta <= F N! sum_i r^i / (beta m + i)! < 2 F N! < F 2^64.
/// This bounds every partial sum too, as every term is nonnegative.
fn binary_exp_taylor_low(a : Coeff, f : Int32, plan : RectPlan) -> Coeff {
  guard plan.terms <= 20 && f > 0 && f % 64 == 0 && a.bit_length() <= f - 4 else {
    return binary_exp_taylor_coeff(a, f, plan)
  }
  let m = plan.block
  let w = f / 64
  // Store p_1 through p_m, each strictly below F. The product writes
  // 2w words for a power, 2w + 1 for Horner. Drop the low w in both.
  let powers = FixedArray::make(m * w, 0UL)
  let scratch = FixedArray::make(2 * w + 1, 0UL)
  let acc = FixedArray::make(w + 1, 0UL)
  for i in 0..<w {
    powers.unsafe_set(i, bin_coeff_word(a, i))
  }
  for j in 2..<=m {
    let u = ((j + 1) / 2 - 1) * w
    let v = (j / 2 - 1) * w
    bin_limbs_product(scratch, 0, powers, u, w, powers, v, w)
    FixedArray::unsafe_blit(powers, (j - 1) * w, scratch, w, w)
  }
  let mut c = 1UL
  for beta = plan.blocks - 1; beta >= 0; beta = beta - 1 {
    if beta < plan.blocks - 1 {
      bin_limbs_product(scratch, 0, powers, (m - 1) * w, w, acc, 0, w + 1)
      FixedArray::unsafe_blit(acc, 0, scratch, w, w + 1)
    }
    let base = beta * m
    for j = m - 1; j > 0; j = j - 1 {
      c = c * (base + j + 1).to_uint64()
      let carry = @binary_kernel.bin_limbs_addmul_1(
        acc,
        0,
        powers,
        (j - 1) * w,
        w,
        c,
      )
      acc.unsafe_set(w, acc.unsafe_get(w) + carry)
    }
    // p_0 = F, so its row contributes only to the high word.
    c = c * (base + 1).to_uint64()
    acc.unsafe_set(w, acc.unsafe_get(w) + c)
  }
  // c = N!. For 13 <= N <= 20, 13!/2 divides c and the other factor
  // is at most 2 * 14 * ... * 20 = 781401600. Both fit in 32 bits.
  // floor(floor(x / d) / e) = floor(x / (d e)) for positive integers.
  if c > 0xffff_ffffUL {
    let d = 3113510400UL
    ignore(bin_coeff_words_div_small(acc, acc, w + 1, d))
    c = c / d
  }
  ignore(bin_coeff_words_div_small(acc, acc, w + 1, c))
  bin_coeff_from_words(acc, w + 1)
}
