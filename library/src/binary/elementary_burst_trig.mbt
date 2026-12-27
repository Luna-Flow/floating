///|
/// `binary_trig_burst_min_precision`, the working precision from which the
/// bit-burst enclosure of `sin` and `cos` replaces the reduction and the series,
/// is per-target policy and lives with the coefficient-kernel thresholds.

///|
/// Test hooks that make the kernel wrong on purpose.
priv struct BurstTrigMutation {
  /// Add `2^mid_bias_bits` units to the midpoint of every stage (0: none). The
  /// guard bits absorb a bias below about `2^40` units in the final rounding.
  mid_bias_bits : Int32
  /// Use fewer terms in the binary-splitting stages than the bound requires.
  split_reduce_terms : Int32
  /// Take `pi` with this many bits fewer than the reduction needs.
  pi_drop_bits : Int32
  /// Swap the two ends of the sine ball in the square root of the cosine.
  cos_swap_ends : Bool
  /// Omit the `+ 1` of the upper end of the cosine ball.
  cos_no_plus_one : Bool
}

///|
let burst_trig_no_mutation : BurstTrigMutation = {
  mid_bias_bits: 0,
  split_reduce_terms: 0,
  pi_drop_bits: 0,
  cos_swap_ends: false,
  cos_no_plus_one: false,
}

///|
/// Enclosure as a midpoint and a radius in units of `2^-F`: the value lies in
/// `[mid - rad, mid + rad]`.
priv struct BurstBall {
  mid : Coeff
  rad : Coeff
}

///|
/// A cosine and a sine ball.
priv struct BurstRotation {
  cos : BurstBall
  sin : BurstBall
}

///|
/// Fixed-point stage for `y = N / 2^s < 1`: the real and imaginary parts of the
/// series of `exp(i y)`. With `t_0 = 2^f`, `t_i = floor(floor(t_{i-1} N / 2^s) / i)`
/// (no second floor for `i = 1`), the cosine series sums the even terms with
/// signs `+ - + ...` and the sine series the odd ones with signs `+ - + ...`.
/// As for `exp` (`fixed_exp_series`), `t_i <= tau_i`, the deficit is below 3, and the first omitted
/// term of each of the two alternating series, which decrease in size, is at
/// most `tau_n < t_n + 3`; so each sum is within `3n + t_n + 3` of its value.
fn burst_trig_fixed_stage(
  numerator : Coeff,
  s : Int32,
  f : Int32,
  mutation : BurstTrigMutation,
) -> BurstRotation? {
  guard fixed_series_run(
      Coeff::one().shift_left(f),
      numerator,
      s,
      4,
      8,
      true,
      20000,
      fn(index) { index.to_uint64() },
    )
    is Some({ sums, term, index, }) else {
    return None
  }
  // sums[0], sums[1], sums[2], sums[3]: cos+, sin+, cos-, sin-
  guard sums[0].sub_checked(sums[2]) is Ok(cos_sum) &&
    sums[1].sub_checked(sums[3]) is Ok(sin_sum) else {
    return None
  }
  let radius = term.add(Coeff::from_uint64((3 * index + 3).to_uint64()))
  let bias = burst_trig_bias(mutation)
  Some({
    cos: { mid: cos_sum.add(bias), rad: radius, },
    sin: { mid: sin_sum.add(bias), rad: radius, },
  })
}

///|
fn burst_trig_bias(mutation : BurstTrigMutation) -> Coeff {
  if mutation.mid_bias_bits > 0 {
    Coeff::one().shift_left(mutation.mid_bias_bits)
  } else {
    Coeff::zero()
  }
}

///|
/// The factored numerator of SplitExpState with N replaced by -N^2
/// and Q_i = (2 i)(2 i + 1) * 2^(2 s) for i > 0. At the root
/// this gives S(y^2) = sum_{k < n} (-y^2)^k / (2k+1)!.
/// The sign of the right block changes for an odd left length.
#valtype
priv struct SplitSinState {
  q : Coeff
  q_shift : Int32
  t : SplitInt
}

///|
fn split_sin_state(
  from : Int32,
  to : Int32,
  powers : SplitPowers,
  s : Int32,
) -> SplitSinState {
  let len = to - from
  let k = from.to_uint64() * 2UL
  if len == 1 {
    return {
      q: if from == 0 {
        Coeff::one()
      } else {
        Coeff::from_uint64(k * (k + 1UL))
      },
      q_shift: if from == 0 {
        0
      } else {
        2 * s
      },
      t: SplitInt::make(false, Coeff::one()),
    }
  }
  if len == 2 && k < 65534UL {
    // All four factors fit in 16 bits. Preserve the sign for the
    // unbounded numerator tests as well as for chunks below one.
    let next = (k + 2UL) * (k + 3UL)
    let first = if from == 0 { 1UL } else { k * (k + 1UL) }
    let left = Coeff::from_uint64(next).shift_left(2 * s)
    let right = powers.numerator
    let t = match left.sub_checked(right) {
      Ok(diff) => SplitInt::make(false, diff)
      Err(_) => SplitInt::make(true, right.sub_checked(left).unwrap())
    }
    let leaves = if from == 0 { 1 } else { 2 }
    return { q: Coeff::from_uint64(first * next), q_shift: leaves * 2 * s, t, }
  }
  // k + 5 < 2^10 keeps the six-factor product in one word.
  // When w = N^2 < 2^(2s), both c * 2^(2s) - w and
  // b * c * 2^(4s) - w * (c * 2^(2s) - w) are positive.
  // For larger numerators use the signed merge instead.
  if len == 3 && k < 1019UL && powers.numerator.bit_length() <= 2 * s {
    let b = (k + 2UL) * (k + 3UL)
    let c = (k + 4UL) * (k + 5UL)
    let a = if from == 0 { 1UL } else { k * (k + 1UL) }
    let w = powers.numerator
    let tail = Coeff::from_uint64(c).shift_left(2 * s).sub_checked(w).unwrap()
    let t = Coeff::from_uint64(b * c)
      .shift_left(4 * s)
      .sub_checked(w.mul(tail))
      .unwrap()
    let leaves = if from == 0 { 2 } else { 3 }
    return {
      q: Coeff::from_uint64(a * b * c),
      q_shift: leaves * 2 * s,
      t: SplitInt::make(false, t),
    }
  }
  let half = len / 2
  let middle = from + half
  let left = split_sin_state(from, middle, powers, s)
  let right = split_sin_state(middle, to, powers, s)
  let signed_right = if half % 2 == 1 {
    SplitInt::make(!right.t.negative, right.t.magnitude)
  } else {
    right.t
  }
  {
    q: left.q.mul(right.q),
    q_shift: left.q_shift + right.q_shift,
    t: split_combine_t(
      left.t,
      powers.get(half),
      signed_right,
      right.q,
      right.q_shift,
    ),
  }
}

///|
/// Enclosure `[low, high]` in units of `2^-f` of `c = sqrt(2^(2f) - s^2)` for
/// every `s` in `[s_low, s_high]`, `0 <= s_low <= s_high <= 2^f`: `c` decreases
/// in `s`, so `low = floor(sqrt(2^(2f) - s_high^2))` and
/// `high = floor(sqrt(2^(2f) - s_low^2)) + 1`, both exact integer operations;
/// `s_low = 0` gives `2^f` (the cosine is at most 1). `None` when
/// the sine bounds are reversed or exceed one.
fn burst_cos_from_sine_bounds(
  s_low : Coeff,
  s_high : Coeff,
  f : Int32,
  mutation : BurstTrigMutation,
) -> (Coeff, Coeff)? {
  let one_unit = Coeff::one().shift_left(f)
  guard s_high.compare(one_unit) <= 0 && s_high.sub_checked(s_low) is Ok(width) else {
    return None
  }
  let square_one = Coeff::one().shift_left(2 * f)
  let low_arg = if mutation.cos_swap_ends { s_low } else { s_high }
  let (low, remainder) = bin_coeff_sqrt_rem_kernel(
    square_one.sub_checked(low_arg.square()).unwrap(),
  )
  if s_low.is_zero() && !mutation.cos_swap_ends {
    return Some((low, one_unit))
  }
  let root = if mutation.cos_swap_ends {
    bin_coeff_sqrt_rem_kernel(square_one.sub_checked(s_high.square()).unwrap()).0
  } else {
    // Maintain q^2 + r = 2^(2f) - s_low^2. The gap to (q + 1)^2 is
    // 2q + 1. The step limit bounds work only, never the result.
    let extra = width.mul(s_high.add(s_low))
    for q = low, r = remainder.add(extra), steps = 0 {
      let gap = q.shift_left(1).add(Coeff::one())
      if r.compare(gap) < 0 {
        break q
      }
      if steps == 8 {
        break bin_coeff_sqrt_rem_kernel(
            square_one.sub_checked(s_low.square()).unwrap(),
          ).0
      }
      continue q.add(Coeff::one()), r.sub_checked(gap).unwrap(), steps + 1
    }
  }
  let high = if mutation.cos_no_plus_one {
    root
  } else {
    root.add(Coeff::one())
  }
  Some((low, high))
}

///|
/// Tighten the certified term limit only for chunks that need a split.
/// Round N up to A * 2^r with A <= 128, so A^8 fits in a word. Then
/// `(N / 2^s)^8 <= 2^-step` for `step = 8(s-r) - bits(A^8 - 1)`.
///
/// For `i = 2^k (1+t)` in a dyadic group, `log2 i >= k+t` by concavity.
/// Summing the t's over full groups below h = 2^k and over h through
/// n = h+j adds `(h-1-k)/2 + j(j+1)/(2h)` to the lower bound on log2(n!)
/// of `fixed_split_terms`. For n >= 3 the bound is strict at i = 3.
/// The sum is monotone, so binary search up to the original certified
/// count. With n <= 1,000,000 all products below fit in Int64.
fn burst_sin_split_terms(
  numerator : Coeff,
  s : Int32,
  f : Int32,
  upper : Int32,
) -> Int32 {
  let m = numerator.bit_length()
  if upper <= 3 || m == 0 || m > s {
    return upper
  }
  let r = Int32::max(0, m - 7)
  let leading = numerator.shift_right(r).to_uint64().unwrap()
  let a = if r == 0 { leading } else { leading + 1UL }
  let a2 = a * a
  let a4 = a2 * a2
  let bits = 64 - (a4 * a4 - 1UL).clz()
  let step = 8L * (s - r).to_int64() - bits.to_int64()
  for low = 3, high = upper {
    if low == high {
      break low
    }
    let mid = (low + high) / 2
    let k = 31 - mid.clz()
    let n = mid.to_int64()
    let h = 1L << k
    let j = n - h
    let whole = k.to_int64() * (n + 1L) - 2L * h + 2L
    let part = 4L * (h - 1L - k.to_int64()) + ((4L * j * (j + 1L)) >> k)
    if n * step + 8L * whole + part >= 8L * f.to_int64() {
      continue low, mid
    }
    continue mid + 1, high
  }
}

///|
/// Choose the fixed-point series below the split threshold. Otherwise
/// use the certified term count for the following binary-splitting stage.
///
/// Binary-splitting stage by the real series of the sine: balls for `cos y` and
/// `sin y` for `y = N / 2^s < 1` and `y <= pi / 2`. `sin y = y S(y^2)`, the
/// partial sum over `n'` terms is the exact rational `T / (Q 2^q_shift)`,
/// `n' = floor(n / 2)` with `n` the term count of the exponential series
/// (`fixed_split_terms`, tightened by `burst_sin_split_terms`), so that
/// the first omitted term of the sine series,
/// of exponent `2 n' + 1 >= n`, is below one unit (the bound of `n` holds for
/// every larger count because `bits(N) <= s`); the series alternates and its
/// terms decrease, so the tail is below 1 unit, the floor loses less than 1,
/// and the quotient plus 1 with radius 2 contains `sin y`. The cosine ball is
/// that of `sqrt(2^(2f) - s^2)` over the sine ball.
fn burst_trig_split_stage_real(
  numerator : Coeff,
  s : Int32,
  f : Int32,
  mutation : BurstTrigMutation,
  split_min_terms~ : Int32 = 0,
) -> BurstRotation? {
  guard fixed_split_terms(numerator, s, f) is Some(required) else {
    return None
  }
  if required < split_min_terms {
    return burst_trig_fixed_stage(numerator, s, f, mutation)
  }
  let count = burst_sin_split_terms(numerator, s, f, required)
  let terms = Int32::max(2, count - mutation.split_reduce_terms)
  let leaves = Int32::max(1, terms / 2)
  let powers = SplitPowers::new(numerator.square(), leaves)
  let state = split_sin_state(0, leaves, powers, s)
  guard !state.t.negative else { return None }
  let scaled = fixed_shift(
    numerator.mul(state.t.magnitude),
    f - s - state.q_shift,
  )
  let bias = burst_trig_bias(mutation)
  let radius = Coeff::from_uint64(2UL)
  let sine_mid = scaled.div_rem_checked(state.q).unwrap().0
    .add(Coeff::one())
    .add(bias)
  let one_unit = Coeff::one().shift_left(f)
  let s_high = {
    let value = sine_mid.add(radius)
    if value.compare(one_unit) > 0 {
      one_unit
    } else {
      value
    }
  }
  let s_low = match sine_mid.sub_checked(radius) {
    Ok(value) => value
    Err(_) => Coeff::zero()
  }
  guard burst_cos_from_sine_bounds(s_low, s_high, f, mutation)
    is Some((cos_low, cos_high)) else {
    return None
  }
  let cos_mid = cos_low.add(cos_high).shift_right(1)
  guard cos_high.sub_checked(cos_mid) is Ok(cos_radius) else { return None }
  Some({
    cos: { mid: cos_mid, rad: cos_radius, },
    sin: { mid: sine_mid, rad: radius, },
  })
}

///|
/// `a * b` of two balls of the same scale `2^-f`: the midpoint of the product
/// is `floor(a.mid b.mid / 2^f)` and the radius covers the floor and the cross
/// terms, `(a.mid b.rad + b.mid a.rad + a.rad b.rad) / 2^f` rounded down, plus 2.
fn burst_ball_mul(left : BurstBall, right : BurstBall, f : Int32) -> BurstBall {
  let rad = match
    burst_short_cross(left.mid, right.mid, right.rad, left.rad, f, None) {
    Some(n) => Coeff::from_uint64(n + 2UL)
    None =>
      left.mid
      .mul(right.rad)
      .add(right.mid.mul(left.rad))
      .add(left.rad.mul(right.rad))
      .shift_right(f)
      .add(Coeff::from_uint64(2UL))
  }
  { mid: left.mid.mul(right.mid).shift_right(f), rad, }
}

///|
/// Folds the stage rotation `(c, s)` into the running `(C, S)`:
/// `C' = C c - S s`, `S' = S c + C s`; all four factors are non-negative, the
/// midpoint of the difference must not be negative (else `None`).
fn burst_trig_fold(
  running : BurstRotation,
  stage : BurstRotation,
  f : Int32,
) -> BurstRotation? {
  let cos_cos = burst_ball_mul(running.cos, stage.cos, f)
  let sin_sin = burst_ball_mul(running.sin, stage.sin, f)
  let sin_cos = burst_ball_mul(running.sin, stage.cos, f)
  let cos_sin = burst_ball_mul(running.cos, stage.sin, f)
  guard cos_cos.mid.sub_checked(sin_sin.mid) is Ok(cos_mid) else { return None }
  Some({
    cos: { mid: cos_mid, rad: cos_cos.rad.add(sin_sin.rad), },
    sin: {
      mid: sin_cos.mid.add(cos_sin.mid),
      rad: sin_cos.rad.add(cos_sin.rad),
    },
  })
}

///|
/// The one component of `burst_trig_fold` that the caller reads: the sine
/// `S' = S c + C s` (`sine`) or the cosine `C' = C c - S s`, with the same
/// integers as in `burst_trig_fold`; the other component of the result is zero
/// and must not be read. Two ball products instead of four.
fn burst_trig_fold_one(
  running : BurstRotation,
  stage : BurstRotation,
  f : Int32,
  sine : Bool,
) -> BurstRotation? {
  let zero = { mid: Coeff::zero(), rad: Coeff::zero(), }
  if sine {
    let sin_cos = burst_ball_mul(running.sin, stage.cos, f)
    let cos_sin = burst_ball_mul(running.cos, stage.sin, f)
    Some({
      cos: zero,
      sin: {
        mid: sin_cos.mid.add(cos_sin.mid),
        rad: sin_cos.rad.add(cos_sin.rad),
      },
    })
  } else {
    let cos_cos = burst_ball_mul(running.cos, stage.cos, f)
    let sin_sin = burst_ball_mul(running.sin, stage.sin, f)
    guard cos_cos.mid.sub_checked(sin_sin.mid) is Ok(cos_mid) else {
      return None
    }
    Some({
      cos: { mid: cos_mid, rad: cos_cos.rad.add(sin_sin.rad), },
      sin: zero,
    })
  }
}

///|
/// Only the requested component of the last rotation is read. Put
/// `U = 2^f`, `y = N/U`, `m = bits(N)` and `a = f-m`. For `3a >= f`,
/// `U(y^3/6 + y^4/24) < 1/6 + 1/24`. Thus the Taylor approximation
/// `J(1-y^2/2) +/- K y` costs at most this many units for `0 <= J,K <= U`.
/// Clamp the two midpoints to this range first. Their true components
/// also lie there, so projection cannot increase either input error.
/// The exact rotation propagates at most the sum of the input radii.
///
/// Keeping m fractional bits of K/U before multiplying by N loses less
/// than one unit. Flooring the result loses less than one more.
/// For `c = 2m-f > 0` the quadratic term is
/// `2^(c-1) (J/U) (N/2^m)^2`. Truncating each of the three factors in
/// [0,1] to c fractional bits loses less than `3/2` units in total, and
/// flooring loses less than one. For `c <= 0` the term is below half a
/// unit. Hence five units cover both products and the Taylor tail.
fn burst_trig_fold_tail(
  running : BurstRotation,
  numerator : Coeff,
  f : Int32,
  sine : Bool,
) -> BurstRotation? {
  let m = numerator.bit_length()
  let a = f - m
  guard m > 0 && a >= (f + 2) / 3 else { return None }
  let main = if sine { running.sin } else { running.cos }
  let other = if sine { running.cos } else { running.sin }
  let j = if main.mid.bit_length() > f {
    Coeff::one().shift_left(f)
  } else {
    main.mid
  }
  let k = if other.mid.bit_length() > f {
    Coeff::one().shift_left(f)
  } else {
    other.mid
  }
  let linear = k.shift_right(a).mul(numerator).shift_right(m)
  let c = m - a
  let base = if c <= 0 {
    j
  } else {
    let square = numerator.shift_right(a).square()
    let correction = j.shift_right(2 * a).mul(square).shift_right(2 * c + 1)
    guard j.sub_checked(correction) is Ok(value) else { return None }
    value
  }
  let mid = if sine {
    base.add(linear)
  } else {
    guard base.sub_checked(linear) is Ok(value) else { return None }
    value
  }
  let rad = main.rad.add(other.rad).add(Coeff::from_uint64(5UL))
  let result : BurstBall = { mid, rad, }
  if sine {
    Some({ ..running, sin: result, })
  } else {
    Some({ ..running, cos: result, })
  }
}

///|
/// Enclosure of `sin(value)` or `cos(value)` by bit-burst. The reduced
/// fraction is cut into chunks and their enclosures are folded by rotation.
fn binary_trig_bounds_burst(
  value : Binary,
  cosine : Bool,
  work_precision : Int32,
  mutation~ : BurstTrigMutation = burst_trig_no_mutation,
  first_chunk? : Int32,
  chunk_factor? : Int32,
  split_min_terms? : Int32,
) -> (Binary, Binary)? {
  let allow_prefix = work_precision >= binary_trig_burst_min_precision &&
    first_chunk is None &&
    chunk_factor is None &&
    split_min_terms is None
  let first_chunk = first_chunk.unwrap_or(
    binary_burst_first_chunk(work_precision),
  )
  let chunk_factor = chunk_factor.unwrap_or(
    binary_burst_chunk_factor(work_precision),
  )
  let split_min_terms = split_min_terms.unwrap_or(
    binary_burst_split_min_terms(work_precision),
  )
  guard fixed_trig_reduce(
      value,
      cosine,
      work_precision + binary_exp_burst_guard_bits,
      pi_drop_bits=mutation.pi_drop_bits,
    )
    is Some({ fraction, f, lz, uses_sine, negative, }) else {
    return None
  }
  // Chunks of R_t.
  let mut running : BurstRotation = {
    cos: { mid: Coeff::one().shift_left(f), rad: Coeff::zero(), },
    sin: { mid: Coeff::zero(), rad: Coeff::zero(), },
  }
  // The first stage is folded into the identity rotation: it is the stage.
  let mut identity = true
  let chunks_ok = fixed_burst_chunks(fraction, f, first_chunk, chunk_factor, fn(
    chunk,
    boundary,
  ) {
    if identity &&
      boundary == 24 &&
      allow_prefix &&
      burst_trig_prefix(chunk, f, mutation) is Some(prefix) {
      running = prefix
      identity = false
      return true
    }
    // The tiny tail needs at most three terms. Keep explicit stages
    // for callers forcing a split and for the stage-bias test hook.
    if !identity &&
      boundary == f &&
      split_min_terms > 3 &&
      mutation.mid_bias_bits == 0 &&
      burst_trig_fold_tail(running, chunk, f, uses_sine) is Some(last) {
      running = last
      return true
    }
    guard burst_trig_split_stage_real(
        chunk,
        boundary,
        f,
        mutation,
        split_min_terms~,
      )
      is Some(stage_rotation) else {
      return false
    }
    if identity {
      running = stage_rotation
      identity = false
    } else {
      // The last fold is needed in the one component the result reads.
      let folded = if boundary == f {
        burst_trig_fold_one(running, stage_rotation, f, uses_sine)
      } else {
        burst_trig_fold(running, stage_rotation, f)
      }
      match folded {
        Some(value) => running = value
        None => return false
      }
    }
    true
  })
  guard chunks_ok else { return None }
  let ball = if uses_sine { running.sin } else { running.cos }
  // The angle error adds 2 units.
  let radius = ball.rad.add(Coeff::from_uint64(2UL))
  guard ball.mid.sub_checked(radius) is Ok(low) && !low.is_zero() else {
    return None
  }
  let high = ball.mid.add(radius)
  guard high.sub_checked(low) is Ok(width) &&
    width.bit_length() <= f - lz - work_precision - 6 else {
    return None
  }
  Some(fixed_enclosure(low, high, -f, work_precision, negative~))
}
