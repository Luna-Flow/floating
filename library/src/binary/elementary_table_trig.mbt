///|
/// The table holds the exact floor at 2240 bits. Taking its leading f
/// bits gives the floor at f bits, including a partial last word.
fn binary_trig_table_floor(row : Int32, f : Int32) -> Coeff {
  let len = (f + 63) / 64
  let drop = len * 64 - f
  let start = (row + 1) * 35 - len
  let words = FixedArray::make(len, 0UL)
  for i in 0..<len {
    let lo = binary_trig_table_words[start + i] >> drop
    words[i] = if drop > 0 && i + 1 < len {
      lo | (binary_trig_table_words[start + i + 1] << (64 - drop))
    } else {
      lo
    }
  }
  bin_coeff_from_words(words, len)
}

///|
/// For P swapping the two components, P R(y) P = R(-y).
#inline
fn burst_trig_swap(value : BurstRotation) -> BurstRotation {
  { cos: value.sin, sin: value.cos, }
}

///|
/// Round each prefix separately, with halfway cases rounded up.
/// For B = 2^stride, P_i = floor(N B^i / 2^24 + 1/2), P_0 = 0.
/// The signed digits D_i = P_i - B P_(i-1) telescope to N at the
/// last level. The first digit lies in [0,B]. For i > 1, the rounding
/// errors lie in (-1/2,1/2], so |D_i| < (B+1)/2 and |D_i| <= B/2.
/// A negative digit implies a nonzero preceding prefix. The new angle
/// P_i / B^i stays in [0,1], as do both exact components. Swapping the
/// two balls before and after a negative step preserves all radii.
fn burst_trig_prefix(
  numerator : Coeff,
  f : Int32,
  mutation : BurstTrigMutation,
) -> BurstRotation? {
  guard f >= binary_trig_burst_min_precision + binary_exp_burst_guard_bits &&
    f <= 2240 &&
    mutation.mid_bias_bits == 0 &&
    mutation.split_reduce_terms == 0 &&
    mutation.pi_drop_bits == 0 &&
    !mutation.cos_swap_ends &&
    !mutation.cos_no_plus_one else {
    return None
  }
  guard numerator.to_uint64() is Some(value) else { return None }
  guard value > 0UL && value < 0x1000000UL else { return None }
  let n = value.to_int()
  let stride = binary_trig_round_digit_bits
  let half = 1 << (stride - 1)
  let mut previous = 0
  let mut rotation : BurstRotation? = None
  for level in 0..<(24 / stride) {
    // At most 18 bits remain. Even 2N + 2^remaining fits in Int32.
    let remaining = 24 - (level + 1) * stride
    let prefix = ((n << 1) + (1 << remaining)) >> (remaining + 1)
    let digit = prefix - (previous << stride)
    previous = prefix
    if digit == 0 {
      continue
    }
    // The first level has B row pairs, the others have B/2 each.
    let start = if level == 0 { 0 } else { (level + 1) * half }
    let magnitude = if digit < 0 { -digit } else { digit }
    let row = 2 * (start + magnitude - 1)
    let stage : BurstRotation = {
      cos: { mid: binary_trig_table_floor(row, f), rad: Coeff::one(), },
      sin: { mid: binary_trig_table_floor(row + 1, f), rad: Coeff::one(), },
    }
    match rotation {
      None => rotation = Some(stage)
      Some(running) => {
        let before = if digit < 0 { burst_trig_swap(running) } else { running }
        guard burst_trig_fold(before, stage, f) is Some(next) else {
          return None
        }
        rotation = Some(if digit < 0 { burst_trig_swap(next) } else { next })
      }
    }
  }
  rotation
}
