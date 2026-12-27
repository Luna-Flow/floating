///|
/// Lower approximation to left * right / B^whole, B=2^64. A term
/// a_i b_j with i+j <= whole-3 contributes less than 1/B to the
/// quotient. There are at most 256^2 terms. Dropping that triangle
/// and flooring loses less than two units in total. Both operands
/// are fully read before out is touched, so out may alias left.
fn binary_ln_table_product(
  out : FixedArray[UInt64],
  left : FixedArray[UInt64],
  n : Int32,
  right : FixedArray[UInt64],
  start : Int32,
  w : Int32,
  scratch : FixedArray[UInt64],
  whole : Int32,
) -> Int32 {
  let len = n + w - whole
  if n <= 0 || w <= 0 || len <= 0 {
    return 0
  }
  if whole < 24 {
    bin_limbs_product(scratch, 0, left, 0, n, right, start, w)
  } else {
    for i in (whole - 2)..<(n + w) {
      scratch.unsafe_set(i, 0UL)
    }
    for i in Int32::max(0, whole - 1 - w)..<n {
      let j = Int32::max(0, whole - 2 - i)
      let carry = @binary_kernel.bin_limbs_addmul_1(
        scratch,
        i + j,
        right,
        start + j,
        w - j,
        left.unsafe_get(i),
      )
      scratch.unsafe_set(i + w, carry)
    }
  }
  for i in 0..<len {
    out.unsafe_set(i, scratch.unsafe_get(whole + i))
  }
  let mut size = len
  while size > 0 && out.unsafe_get(size - 1) == 0UL {
    size -= 1
  }
  size
}

///|
/// Add floor(X/d) using a quotient by D = d * factor. After skipping
/// offset words of the group quotient, q = floor(X/D). The remainder
/// X - q*D lies in [0,D), so one wrapping subtraction recovers it
/// exactly. The whole sum fits its block since atanh(z) < 1.
fn binary_ln_table_add_quotient(
  sum : FixedArray[UInt64],
  quotient : FixedArray[UInt64],
  offset : Int32,
  low : UInt64,
  d : UInt64,
  factor : UInt64,
) -> Unit {
  let r = low - quotient.unsafe_get(offset) * (d * factor)
  ignore(
    @binary_kernel.bin_limbs_addmul_1(
      sum,
      0,
      quotient,
      offset,
      sum.length(),
      factor,
    ),
  )
  let mut carry = r / d
  let mut i = 0
  while carry != 0UL {
    let old = sum[i]
    let next = old + carry
    sum[i] = next
    carry = if next < old { 1UL } else { 0UL }
    i += 1
  }
}

///|
/// One power P contributes to several blocks at different word scales.
/// Share a division across up to three blocks with divisors spaced by 2m.
/// N <= 416, so D <= 831^3 < 2^30. Missing factors are one.
/// Shifting floor(P / D) by t words gives floor((P >> (64t)) / D).
#inline(never)
fn binary_ln_table_groups(
  sums : Array[FixedArray[UInt64]],
  power : FixedArray[UInt64],
  length : Int32,
  quotient : FixedArray[UInt64],
  terms : Int32,
  m : Int32,
  step : Int32,
  j : Int32,
) -> Unit {
  let mut beta = 0
  while beta < sums.length() {
    let n = beta * m + j
    let drop = beta * step
    let len = length - drop
    if n >= terms || len <= 0 {
      break
    }
    let second = n + m < terms && step < len
    let third = n + 2 * m < terms && 2 * step < len
    let a = (2 * n + 1).to_uint64()
    let b = if second { (2 * (n + m) + 1).to_uint64() } else { 1UL }
    let c = if third { (2 * (n + 2 * m) + 1).to_uint64() } else { 1UL }
    let divisor = a * b * c
    if drop == 0 {
      ignore(bin_coeff_words_div_small(power, quotient, len, divisor))
    } else {
      FixedArray::unsafe_blit(quotient, 0, power, drop, len)
      ignore(bin_coeff_words_div_small(quotient, quotient, len, divisor))
    }
    // Zero-extend to the full destination width so that the native
    // multiply-add propagates carries through all previously summed words.
    for i in len..<sums[beta].length() {
      quotient.unsafe_set(i, 0UL)
    }
    binary_ln_table_add_quotient(
      sums[beta],
      quotient,
      0,
      power.unsafe_get(drop),
      a,
      b * c,
    )
    if second {
      binary_ln_table_add_quotient(
        sums[beta + 1],
        quotient,
        step,
        power.unsafe_get(drop + step),
        b,
        a * c,
      )
    }
    if third {
      binary_ln_table_add_quotient(
        sums[beta + 2],
        quotient,
        2 * step,
        power.unsafe_get(drop + 2 * step),
        c,
        a * b,
      )
    }
    beta += 3
  }
}

///|
/// For z < 2^-k with Z = floor(2^f z), take N = ceil(f/(2k))
/// terms of atanh z. The remaining tail is at most
/// z^(2N+1)/(1-z^2) < 2^-f. Use m terms in each block.
/// Q=floor(Z^2/2^f) is short by < 1+2z units. Odd powers P_j
/// start at Z and multiply by Q/2^f. Even with two lost units per
/// product the deficit is below 3 (3 z^2 + z(1+2z) + 2 < 3).
/// G, the product of P_(m-1) and Z, estimates 2^f z^(2m) from below
/// with deficit below 2+4z < 3.
///
/// Block beta uses the scale S_beta = 2^f / B^(beta h), with
/// B=2^64 and h=floor(2km/64). Every scale is at least B since
/// beta m < N. Each floor(P_j / (B^(beta h) (2(beta m+j)+1))) loses
/// at most four units at this scale. Horner multiplies the next suffix by
/// G truncated to the current scale and divides by S_(beta+1). Its
/// inherited error factor B^h z^(2m) is at most one. Truncating G
/// and its original deficit lose less than four units times the exact
/// suffix z/(1-z^2) < 1/2, hence less than two units. Allow two
/// more for the product and floor. Thus (4m+4) units per block plus
/// one for the tail cover the error in the final value.
fn binary_ln_table_sum(z : Coeff, f : Int32) -> (Coeff, Int32)? {
  let k = f - z.bit_length()
  guard k >= 10 && f % 64 == 0 && f > 0 && f <= 8320 else { return None }
  // Derive Q here so its word count cannot exceed the multiplier capacity.
  let q = z.square().shift_right(f)
  let terms = (f + 2 * k - 1) / (2 * k)
  let plan = rect_plan(terms, f)
  let m = plan.block
  let limbs = f / 64
  let step = 2 * k * m / 64
  let error = (4 * m + 4) * plan.blocks + 1
  let width = (q.bit_length() + 63) / 64
  let multiplier = FixedArray::make(limbs, 0UL)
  let power = FixedArray::make(limbs, 0UL)
  let scratch = FixedArray::make(2 * limbs, 0UL)
  let mut length = (z.bit_length() + 63) / 64
  for i in 0..<length {
    power.unsafe_set(i, bin_coeff_word(z, i))
  }
  for i in 0..<width {
    multiplier.unsafe_set(i, bin_coeff_word(q, i))
  }
  let sums : Array[FixedArray[UInt64]] = Array::makei(plan.blocks, fn(beta) {
    FixedArray::make(limbs - beta * step, 0UL)
  })
  let quotient = FixedArray::make(limbs, 0UL)
  let grouped = limbs >= 24 && plan.blocks >= 3
  for j in 0..<m {
    if grouped {
      binary_ln_table_groups(sums, power, length, quotient, terms, m, step, j)
    } else {
      for beta in 0..<plan.blocks {
        let n = beta * m + j
        let drop = beta * step
        let len = length - drop
        if n >= terms || len <= 0 {
          break
        }
        if n == 0 {
          fixed_limbs_add(sums[beta], power, length, limbs)
        } else {
          for i in 0..<len {
            quotient.unsafe_set(i, power.unsafe_get(i + drop))
          }
          ignore(
            bin_coeff_words_div_small(
              quotient,
              quotient,
              len,
              (2 * n + 1).to_uint64(),
            ),
          )
          fixed_limbs_add(sums[beta], quotient, len, limbs - drop)
        }
      }
    }
    if j + 1 < m {
      length = binary_ln_table_product(
        power, power, length, multiplier, 0, width, scratch, limbs,
      )
      if length == 0 {
        break
      }
    }
  }
  if length == 0 || plan.blocks == 1 {
    return Some((bin_coeff_from_words(sums[0], limbs), error))
  }
  let zlen = (z.bit_length() + 63) / 64
  for i in 0..<zlen {
    multiplier.unsafe_set(i, bin_coeff_word(z, i))
  }
  let glen = binary_ln_table_product(
    power, power, length, multiplier, 0, zlen, scratch, limbs,
  )
  for beta = plan.blocks - 2; beta >= 0; beta = beta - 1 {
    let drop = beta * step
    let next = limbs - drop - step
    let len = binary_ln_table_product(
      quotient,
      sums[beta + 1],
      next,
      power,
      drop,
      glen - drop,
      scratch,
      next,
    )
    fixed_limbs_add(sums[beta], quotient, len, limbs - drop)
  }
  Some((bin_coeff_from_words(sums[0], limbs), error))
}
