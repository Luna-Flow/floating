///|
/// Integer square root with remainder on word arrays (issue #19, stage 4):
/// Zimmermann's Karatsuba square root, `SqrtRem`, with every block a whole
/// number of 64-bit limbs, so that a level costs one division, one square and
/// a few array copies instead of about twenty-five `Coeff` temporaries.
///
/// The radicand is shifted left by an even number of bits, below 128, so that
/// it has an even number `n` of limbs with the top two bits not both zero
/// (`N >= B^n / 4`, the normalisation under which the quotient estimate is at
/// most one block). With `l = n / 4` limbs per block `X = 2^(64 l)` the value
/// is `N = H X^2 + a1 X + a0`; the root `s'` and remainder `r'` of the top
/// part `H` come from the recursion, `(q, u) = divrem(r' X + a1, 2 s')`,
/// `s = s' X + q` and `r = u X + a0 - q^2`, corrected by one if `r` is
/// negative. A quotient of exactly `X` is capped at `X - 1`: the root cannot
/// exceed `s' X + X - 1` because `H < (s' + 1)^2`, so the capped root is the
/// root and its remainder is at most `2 s`. The base case covers up to 256 bits.
/// The root of the original radicand is `s' >> t` for the
/// shift `2 t`, and its remainder is `(r' + e (2 s' - e)) >> 2 t` for
/// `e = s' mod 2^t`, which needs only a one-limb product.

///|
/// Two or four already normalized words. With B = 2^64 and upper
/// root h >= B/2, write the top two words as h^2 + r, 0 <= r <= 2h.
/// The low digit q = floor((r B + a1)/(2h)) is at most B. Divide
/// the halved numerator by h, recovering the division remainder from
/// its low word. For q = B use B-1 and remainder 2h + a1 instead.
/// The root is h B + q or one less. In the latter case q > 0 and
/// adding 2(h B + q)-1 to the negative remainder cancels its top -1.
fn bin_coeff_sqrt_base(
  source : FixedArray[UInt64],
  start : Int32,
  n : Int32,
  root : FixedArray[UInt64],
  rem : FixedArray[UInt64],
) -> Unit {
  let high = source.unsafe_get(start + n - 1)
  let low = source.unsafe_get(start + n - 2)
  let h = bin_coeff_isqrt128(high, low)
  let r0 = low - h * h
  let r1 = high - bin_coeff_mul_high(h, h) - (if r0 > low { 1UL } else { 0UL })
  if n == 2 {
    root.unsafe_set(0, h)
    rem.unsafe_set(0, r0)
    rem.unsafe_set(1, r1)
    return
  }
  let a1 = source.unsafe_get(start + 1)
  let a0 = source.unsafe_get(start)
  let top = (r1 << 63) | (r0 >> 1)
  let mut q = 0xffff_ffff_ffff_ffffUL
  let mut u1 = 0UL
  let mut u0 = 0UL
  if top < h {
    let next = (r0 << 63) | (a1 >> 1)
    q = binary_fast_div_wide(top, next, h)
    let rest = next - q * h
    u0 = (rest << 1) | (a1 & 1UL)
    u1 = rest >> 63
  } else {
    u0 = (h << 1) + a1
    u1 = if u0 < a1 { 2UL } else { 1UL }
  }
  let mut d0 = a0 - q * q
  let borrow = if d0 > a0 { 1UL } else { 0UL }
  let mut d1 = u0 - bin_coeff_mul_high(q, q) - borrow
  let mut d2 = u1 - (if d1 > u0 { 1UL } else { 0UL })
  if d2 == 0xffff_ffff_ffff_ffffUL {
    let add0 = (q << 1) - 1UL
    let add1 = (h << 1) | ((q - 1UL) >> 63)
    d0 += add0
    let mid = d1 + add1
    d1 = mid + (if d0 < add0 { 1UL } else { 0UL })
    d2 = if mid < add1 || d1 < mid { 1UL } else { 0UL }
    q -= 1UL
  }
  root.unsafe_set(0, q)
  root.unsafe_set(1, h)
  rem.unsafe_set(0, d0)
  rem.unsafe_set(1, d1)
  rem.unsafe_set(2, d2)
}

///|
/// Try rounding the uncapped estimate s = s' X + q in place. For
/// D = N - s² = u X + a0 - q² the nearest root is s-1 if D <= -s,
/// s+1 if D > s and s otherwise. Neither half-integer can square
/// to an integer. The estimate is at most one above floor(sqrt(N)).
///
/// Write R = 2^(64 high_half), T = 2^30 and scale by T/(R X).
/// The scaled s and u X + a0 have floors root_top and partial_top.
/// The latter uses u = 2r + low_bit, where dividend now holds r.
/// If R = X and v = floor(q T/X), the scaled q² lies in
/// [v²/T, (v+1)²/T), hence within [square, square+3). For R > X
/// it is below T/2^64. All prefix products fit in 60 bits.
fn bin_coeff_sqrt_try_nearest(
  root : FixedArray[UInt64],
  dividend : FixedArray[UInt64],
  block : Int32,
) -> Bool {
  let high_half = root.length() - block
  let root_top = (root[root.length() - 1] >> 34).reinterpret_as_int64()
  let partial_top = (dividend[high_half - 1] >> 33).reinterpret_as_int64()
  let square = if high_half == block {
    let v = (root[block - 1] >> 34).reinterpret_as_int64()
    (v * v) >> 30
  } else {
    0L
  }
  // Strict bounds for the scaled D. Leave ambiguity and carries
  // across a word boundary to the exact square and remainder.
  let low = partial_top - square - 3L
  let high = partial_top - square + 1L
  if low >= root_top + 1L && root[0] != 0xFFFF_FFFF_FFFF_FFFFUL {
    root[0] = root[0] + 1UL
    return true
  }
  if high <= -root_top - 1L && root[0] != 0UL {
    root[0] = root[0] - 1UL
    return true
  }
  low >= -root_top && high <= root_top
}

///|
/// Root (`n / 2` limbs) and remainder (`n / 2 + 1` limbs) of the normalised
/// `n` limbs `source[start ..< start + n]`, `n` even.
/// Only the outermost caller may request `nearest_only`. An empty
/// remainder then signals a rounded root, never an exact remainder.
fn bin_coeff_sqrt_words_recursive(
  source : FixedArray[UInt64],
  start : Int32,
  n : Int32,
  nearest_only~ : Bool = false,
) -> (FixedArray[UInt64], FixedArray[UInt64]) {
  let half = n / 2
  let root = FixedArray::make(half, 0UL)
  let rem = FixedArray::make(half + 1, 0UL)
  let work = FixedArray::make(half + bin_coeff_words_scratch_len(n / 4), 0UL)
  let rounded = bin_coeff_sqrt_into(
    source, start, n, root, rem, work, nearest_only,
  )
  (root, if rounded { bin_coeff_sqrt_empty_scratch } else { rem })
}

///|
/// Form (2 r + bit) X + a0 - q² in rem modulo B^(half+1). The two
/// blocks of X = B^block are independent except for one borrow.
/// Finish both subtractions in the same pass, then settle the borrow
/// from the low block. When half is odd, r has one extra word at
/// rem[block]. Save it before the upper block overwrites it.
/// A shared source starts above the remainder prefix.
fn bin_coeff_sqrt_difference(
  source : FixedArray[UInt64],
  start : Int32,
  rem : FixedArray[UInt64],
  square : FixedArray[UInt64],
  half : Int32,
  block : Int32,
  bit : UInt64,
) -> Unit {
  let odd = half > 2 * block
  let extra = if odd { rem.unsafe_get(block) } else { 0UL }
  let mut next = bit
  let mut low_borrow = 0UL
  let mut high_borrow = 0UL
  for i in 0..<block {
    let word = rem.unsafe_get(i)
    let high = (word << 1) | next
    next = word >> 63
    let low = source.unsafe_get(start + i)
    let a = low - square.unsafe_get(i)
    let b = high - square.unsafe_get(block + i)
    rem.unsafe_set(i, a - low_borrow)
    rem.unsafe_set(block + i, b - high_borrow)
    // A wrapped difference is nonzero, so these borrows are exclusive.
    low_borrow = (if a > low { 1UL } else { 0UL }) +
      (if a < low_borrow { 1UL } else { 0UL })
    high_borrow = (if b > high { 1UL } else { 0UL }) +
      (if b < high_borrow { 1UL } else { 0UL })
  }
  let last = (extra << 1) | next
  rem.unsafe_set(2 * block, last - high_borrow)
  if odd {
    rem.unsafe_set(
      half,
      (extra >> 63) - (if last < high_borrow { 1UL } else { 0UL }),
    )
  }
  let first = rem.unsafe_get(block)
  rem.unsafe_set(block, first - low_borrow)
  if first < low_borrow {
    for i in (block + 1)..<=half {
      let word = rem.unsafe_get(i)
      rem.unsafe_set(i, word - 1UL)
      if word != 0UL {
        break
      }
    }
  }
}

///|
/// Reuse three arrays at every level. The recursive root and remainder
/// are prefixes of root and rem. Each grows by block words toward the
/// high end, so descending copies preserve their unread words. work
/// holds the quotient, then its square and any Karatsuba scratch.
///
/// On an exact return with at least two root words, work[0] holds
/// their leading two-word reciprocal. All levels use the same one:
/// if h = floor(sqrt(H)), then h² X² <= N < (h+1)² X², so the
/// root starts with h even when the quotient was capped or reduced.
/// A final rounding carry can change the prefix only after its last use.
/// Only an outer nearest-only call may return true.
fn bin_coeff_sqrt_into(
  source : FixedArray[UInt64],
  start : Int32,
  n : Int32,
  root : FixedArray[UInt64],
  rem : FixedArray[UInt64],
  work : FixedArray[UInt64],
  nearest_only : Bool,
) -> Bool {
  let half = n / 2
  if n <= 4 {
    bin_coeff_sqrt_base(source, start, n, root, rem)
    if n == 4 {
      work.unsafe_set(0, bin_knuth_divisor_reciprocal(root, 2))
    }
    return false
  }
  let block = n / 4
  let high_len = n - 2 * block
  let high_half = high_len / 2
  ignore(
    bin_coeff_sqrt_into(
      source,
      start + 2 * block,
      high_len,
      root,
      rem,
      work,
      false,
    ),
  )
  // `D = high_remainder * X + a1` has `high_half + 1 + block` limbs. Dividing
  // by `2 s'` is dividing `floor(D / 2)` by `s'` (`floor(D / (2 s')) =
  // floor(floor(D / 2) / s')`), and `s'` already has its top bit set (the
  // radicand is normalised), so Knuth's divisor needs no shift and no copy.
  // The remainder of `D` by `2 s'` is `2 r + (D mod 2)` for the remainder `r`
  // of `floor(D / 2)` by `s'`.
  let mut upper = rem.unsafe_get(high_half)
  for index = high_half - 1; index >= 0; index = index - 1 {
    let word = rem.unsafe_get(index)
    rem.unsafe_set(block + index, ((word >> 1) | (upper << 63)).lnot())
    upper = word
  }
  for index = block - 1; index >= 0; index = index - 1 {
    let word = source.unsafe_get(start + block + index)
    rem.unsafe_set(index, ((word >> 1) | (upper << 63)).lnot())
    upper = word
  }
  let low_bit = upper & 1UL
  let reciprocal = work.unsafe_get(0)
  // A strictly smaller leading word proves floor(D/2) < s' X.
  // Otherwise include a zero high word and allow the capped digit.
  // The fused quotient rows need only the first pair in ordinary
  // form. Every quotient word is written, including zero digits.
  let leading = rem.unsafe_get(half - 1).lnot()
  rem.unsafe_set(half - 1, leading)
  let count = if leading < root.unsafe_get(high_half - 1) {
    rem.unsafe_set(half - 2, rem.unsafe_get(half - 2).lnot())
    block
  } else {
    rem.unsafe_set(half, 0UL)
    block + 1
  }
  ignore(
    bin_knuth_digits(rem, root, high_half, work, count, reciprocal, false, true),
  )
  // the estimate is at most X; a quotient of exactly X is capped at X - 1
  let capped = count > block && work.unsafe_get(block) != 0UL
  guard !capped || work.unsafe_get(block) == 1UL else {
    abort("Coeff square root quotient estimate exceeded X")
  }
  for i = high_half - 1; i >= 0; i = i - 1 {
    root.unsafe_set(block + i, root.unsafe_get(i))
  }
  if capped {
    for index in 0..<block {
      root.unsafe_set(index, 0xffff_ffff_ffff_ffffUL)
    }
  } else {
    FixedArray::unsafe_blit(root, 0, work, 0, block)
  }
  if nearest_only && !capped && bin_coeff_sqrt_try_nearest(root, rem, block) {
    return true
  }
  // The signed difference fits in half+1 words. A negative one is
  // strictly above -B^half and therefore has an all-ones high word.
  if block == 1 {
    let q = root.unsafe_get(0)
    work.unsafe_set(0, q * q)
    work.unsafe_set(1, bin_coeff_mul_high(q, q))
  } else if block == 2 {
    bin_coeff_square128_into(root.unsafe_get(1), root.unsafe_get(0), work)
  } else {
    bin_coeff_words_sqr_scratch(work, 0, root, 0, block, work, 2 * block)
  }
  bin_coeff_sqrt_difference(source, start, rem, work, half, block, low_bit)
  if capped {
    // Capping q at X-1 increases the partial remainder by 2 s' X.
    let carry = bin_limbs_addmul_1(rem, block, root, block, high_half, 2UL)
    rem.unsafe_set(half, rem.unsafe_get(half) + carry)
  }
  if rem.unsafe_get(half) == 0xffff_ffff_ffff_ffffUL {
    // one too large: root - 1, remainder + 2 (root - 1) + 1
    let mut index = 0
    while root.unsafe_get(index) == 0UL {
      root.unsafe_set(index, 0xFFFF_FFFF_FFFF_FFFFUL)
      index += 1
    }
    root.unsafe_set(index, root.unsafe_get(index) - 1UL)
    let carry = bin_limbs_addmul_1(rem, 0, root, 0, half, 2UL)
    rem.unsafe_set(half, rem.unsafe_get(half) + carry)
    let mut position = 0
    let mut increment = 1UL
    while increment != 0UL && position <= half {
      let total = rem.unsafe_get(position) + increment
      rem.unsafe_set(position, total)
      increment = if total == 0UL { 1UL } else { 0UL }
      position += 1
    }
  }
  work.unsafe_set(0, reciprocal)
  false
}

///|
let bin_coeff_sqrt_empty_scratch : FixedArray[UInt64] = FixedArray::make(0, 0UL)

///|
/// The root and remainder of the original radicand from those of the
/// normalised one (`radicand * 2^shift`, `shift` even, `limbs` limbs).
fn bin_coeff_sqrt_rem_normalized(
  source : FixedArray[UInt64],
  limbs : Int32,
  shift : Int32,
) -> (Coeff, Coeff) {
  let (root_words, remainder_words) = bin_coeff_sqrt_words_recursive(
    source, 0, limbs,
  )
  let root = bin_coeff_from_words(root_words, limbs / 2)
  let remainder = bin_coeff_from_words(remainder_words, limbs / 2 + 1)
  if shift == 0 {
    return (root, remainder)
  }
  let half_shift = shift / 2
  let error = root_words.unsafe_get(0) & ((1UL << half_shift) - 1UL)
  let error_value = Coeff::from_uint64(error)
  let original_remainder = remainder
    .add(error_value.mul(root.shift_left(1).sub_checked(error_value).unwrap()))
    .shift_right(shift)
  (root.shift_right(half_shift), original_remainder)
}

///|
/// Square root with remainder of a value of more than 256 bits.
fn bin_coeff_sqrt_rem_words_recursive(value : Coeff) -> (Coeff, Coeff) {
  let bits = value.bit_length()
  let mut limbs = (bits + 63) / 64
  if limbs % 2 == 1 {
    limbs += 1
  }
  let shift = (limbs * 64 - bits) & -2
  let normalized = value.shift_left(shift)
  guard normalized.used == limbs else {
    abort("Coeff square root normalisation lost its width")
  }
  bin_coeff_sqrt_rem_normalized(normalized.words, limbs, shift)
}

///|
/// `value << shift` as exactly `limbs` little-endian limbs (the shifted value
/// must fit).
fn bin_coeff_words_shifted(
  value : Coeff,
  shift : Int32,
  limbs : Int32,
) -> FixedArray[UInt64] {
  bin_coeff_shifted_xor(value, shift, limbs, 0UL)
}

///|
/// The active quotient window consumes complemented limbs. XOR
/// the shifted value and its padding during the same pass.
#inline
fn bin_coeff_shifted_xor(
  value : Coeff,
  shift : Int32,
  limbs : Int32,
  mask : UInt64,
) -> FixedArray[UInt64] {
  let words = FixedArray::make(limbs, mask)
  let word_shift = shift / 64
  let bit_shift = shift % 64
  let len = bin_coeff_word_len(value)
  if bit_shift == 0 {
    if mask == 0UL {
      FixedArray::unsafe_blit(words, word_shift, value.words, 0, len)
    } else {
      for index in 0..<len {
        words.unsafe_set(
          index + word_shift,
          value.words.unsafe_get(index) ^ mask,
        )
      }
    }
  } else {
    let back = 64 - bit_shift
    let mut carry = 0UL
    for index in 0..<len {
      let word = value.words.unsafe_get(index)
      words.unsafe_set(index + word_shift, ((word << bit_shift) | carry) ^ mask)
      carry = word >> back
    }
    if len + word_shift < limbs {
      words.unsafe_set(len + word_shift, carry ^ mask)
    }
  }
  words
}

///|
/// `bin_coeff_sqrt_rem_kernel(value << scale)` without forming the shifted
/// value twice: for a radicand of more than 256 bits the recursion needs an
/// even number of limbs with a set bit in the top two, and that normalising
/// shift is folded into the shift by `scale`.
pub fn bin_coeff_sqrt_rem_scaled(
  value : Coeff,
  scale : Int32,
) -> (Coeff, Coeff) {
  let bits = value.bit_length() + scale
  if bits <= 256 || value.is_zero() {
    return bin_coeff_sqrt_rem_kernel(value.shift_left(scale))
  }
  let mut limbs = (bits + 63) / 64
  if limbs % 2 == 1 {
    limbs += 1
  }
  let shift = (limbs * 64 - bits) & -2
  let source = bin_coeff_words_shifted(value, scale + shift, limbs)
  bin_coeff_sqrt_rem_normalized(source, limbs, shift)
}

///|
/// The root and remainder of `value << scale`, packed into one value so that no
/// tuple is returned (it would be a heap object), for a radicand whose root has
/// at least `precision` bits:
///
/// - if the root has exactly `precision` bits, the root rounded to nearest
///   (`root + 1` when the remainder exceeds the root, the square root then lies
///   above `root + 1/2`; it never equals it), at the exponent of the root. This
///   value has `precision` bits, or `precision + 1` when the increment carries;
/// - otherwise `4 * root + 2 * b + s` with `b = 1` when the remainder exceeds
///   the root and `s = 1` when it is not zero: the two low bits are the round
///   and sticky bits under the root, the value has `precision + 3` bits or more
///   and its exponent is two below that of the root.
///
/// The caller tells the cases apart by the bit length (`<= precision + 1`).
///
/// A wide result owns its words, including any spare capacity.
/// Callers may transfer the array or modify it once they own it.
pub fn bin_coeff_sqrt_scaled_rounded(
  value : Coeff,
  scale : Int32,
  precision : Int32,
) -> Coeff {
  let (root, remainder) = bin_coeff_sqrt_rem_scaled(value, scale)
  let above_half = remainder.compare(root) > 0
  if root.bit_length() == precision {
    return if above_half { root.add(Coeff::one()) } else { root }
  }
  let low = if above_half {
    3UL
  } else if remainder.is_zero() {
    0UL
  } else {
    1UL
  }
  bin_coeff_shift2_or(root, low)
}

///|
/// Extend a normalized root prefix one digit at a time, keeping
/// r = 2F + b, 0 <= r <= 2h. The next pair a1,a0 gives
///
///   D = F B + floor((b B + a1)/2)
///   x = floor(((a1 mod 2) B + a0)/2).
///
/// The exact digit cannot exceed floor(D/h) since its square adds
/// a nonnegative term. Ignoring low words of h can only raise the
/// trial. Decline on a wide trial or negative residual. Otherwise
/// q is exact and the new parity is (a0-q) mod 2. Its half remainder
/// is D B + x - q h B - floor((q² + 1 - (a0 mod 2))/2).
///
/// For odd q = 2t+1 the last term is q t + e with
/// e = t+1-(a0 mod 2). Use x-e and t if x >= e, or x-e+q and t+1
/// otherwise. Both adjusted low words fit because 0 <= e <= q.
/// For even q use e=0. This folds the square into the same addmul
/// as h q without a separate carry chain or a square buffer.
///
/// The consumed pairs hold the complemented low words of F. Its
/// highest pair stays in registers. Return the reciprocal and b in
/// work[0..2), and complemented F in work[offset..offset+n).
fn bin_coeff_sqrt_half_prefix(
  source : FixedArray[UInt64],
  start : Int32,
  n : Int32,
  root : FixedArray[UInt64],
  work : FixedArray[UInt64],
  offset : Int32,
) -> Bool {
  bin_coeff_sqrt_base(source, start + 2 * n - 4, 4, root, work)
  let d1 = root.unsafe_get(1)
  let d0 = root.unsafe_get(0)
  root.unsafe_set(n - 2, d0)
  root.unsafe_set(n - 1, d1)
  let reciprocal = bin_knuth_reciprocal_3by2(d1, d0)
  let mut u2 = (work.unsafe_get(2) << 63) | (work.unsafe_get(1) >> 1)
  let mut u1 = (work.unsafe_get(1) << 63) | (work.unsafe_get(0) >> 1)
  let mut bit = work.unsafe_get(0) & 1UL
  for m = 2; m < n; m = m + 1 {
    guard u2 < d1 || (u2 == d1 && u1 < d0) else { return false }
    let slot = n - m - 1
    let at = start + 2 * slot
    let a0 = source.unsafe_get(at)
    let a1 = source.unsafe_get(at + 1)
    source.unsafe_set(at + 1, ((bit << 63) | (a1 >> 1)).lnot())
    let u0 = source.unsafe_get(at + m - 1).lnot()
    let q = bin_knuth_digit_3by2(work, 0, u2, u1, u0, d1, d0, reciprocal)
    let x = (a1 << 63) | (a0 >> 1)
    let t = q >> 1
    let e = (t + (a0.lnot() & 1UL)) & (0UL - (q & 1UL))
    let bump = if x < e { 1UL } else { 0UL }
    source.unsafe_set(at, (x - e + (q & (0UL - bump))).lnot())
    root.unsafe_set(slot, t + bump)
    let folded = bin_limbs_addmul_1(source, at, root, slot, m - 1, q)
    root.unsafe_set(slot, q)
    u1 = work.unsafe_get(0)
    u2 = work.unsafe_get(1)
    let borrow = if u1 < folded { 1UL } else { 0UL }
    guard u2 >= borrow else { return false }
    u1 -= folded
    u2 -= borrow
    bit = (a0 ^ q) & 1UL
  }
  work.unsafe_set(0, reciprocal)
  work.unsafe_set(1, bit)
  FixedArray::unsafe_blit(work, offset, source, start, n - 2)
  work.unsafe_set(offset + n - 2, u1.lnot())
  work.unsafe_set(offset + n - 1, u2.lnot())
  true
}

///|
/// Project a normalized N directly to the nearest root, or to the
/// two directed roots of N and N + delta. The latter case supplies
/// increment = delta T/U, the former -1. Write the lower result to root
/// and return the number of unit steps to the upper one (0 for nearest).
/// Return -1 on ambiguity. The source is consumed even in that case.
///
/// Write B = 2^64, X = B^k, U = B^n X, T = 2^30, 2 <= n <= 256,
/// k <= n. As in the exact recursion N = (h² + r) X² + a1 X + a0.
/// Compute Q = q B + f by short division with a whole guard limb.
/// For D = r X + a1, the contract of bin_coeff_knuth_short_core gives
/// Q - 2n < B D / (2h) < Q + 1. A successful Q has k+1 limbs or less.
/// Let m = h X + q. Then
///
///   (N - m²)/U = 2(h/B^n)(f/B + e) + a0/U - q²/U
///
/// with -2n/B < e < 1/B. We need only the leading bits. Replacing
/// h/B^n and f/B by their T-grid floors costs < 4/T in the product.
/// If n = k, replacing q/X by its floor costs < 2/T in the square.
/// Otherwise q²/U < 1/B. The a0 and e terms together cost < 1/T.
/// Including one final floor, the scaled difference is in (z-8,z+8).
/// All prefix products fit in signed 62 bits.
fn bin_coeff_sqrt_project(
  source : FixedArray[UInt64],
  root : FixedArray[UInt64],
  increment : Int64,
) -> Int32 {
  let w = root.length()
  let k = w / 2
  let n = w - k
  // Save the top three words of a1 before the recursive path
  // overwrites the low source prefix with its remainder.
  let a1 = source.unsafe_get(2 * k - 1)
  let a2 = if k >= 2 { source.unsafe_get(2 * k - 2) } else { 0UL }
  let a3 = if k >= 3 { source.unsafe_get(2 * k - 3) } else { 0UL }
  let sequential = n <= 32
  let space = if sequential {
    k + 3
  } else {
    Int32::max(n + 1 + bin_coeff_words_scratch_len(n / 2), k + 3)
  }
  let work = FixedArray::make(space, 0UL)
  // D << 63 without its n-2 unused low words. The offset is 2 or
  // 3, leaving room for the leading words of the next input block.
  let offset = k + 3 - n
  if sequential {
    guard bin_coeff_sqrt_half_prefix(source, 2 * k, n, root, work, offset) else {
      return -1
    }
  } else {
    ignore(bin_coeff_sqrt_into(source, 2 * k, 2 * n, root, source, work, false))
    let mut top = source.unsafe_get(n)
    for i = n - 1; i >= 0; i = i - 1 {
      let word = source.unsafe_get(i)
      work.unsafe_set(offset + i, ((top << 63) | (word >> 1)).lnot())
      top = word
    }
    work.unsafe_set(1, top & 1UL)
  }
  let reciprocal = work.unsafe_get(0)
  let top = work.unsafe_get(1)
  work.unsafe_set(offset - 1, ((top << 63) | (a1 >> 1)).lnot())
  work.unsafe_set(offset - 2, ((a1 << 63) | (a2 >> 1)).lnot())
  if offset == 3 {
    work.unsafe_set(0, ((a2 << 63) | (a3 >> 1)).lnot())
  }
  guard bin_knuth_short_in_place(work, k + 1, root, n, reciprocal) else {
    return -1
  }
  let a = (root.unsafe_get(n - 1) >> 34).reinterpret_as_int64()
  let b = (work.unsafe_get(0) >> 34).reinterpret_as_int64()
  let v = if n == k {
    (work.unsafe_get(k) >> 34).reinterpret_as_int64()
  } else {
    0L
  }
  let z = (2L * a * b - v * v) >> 30
  let lo = z - 8L
  let hi = z + 8L
  // a <= m T/U < a + 1. First prove m-1 < sqrt(N) < m+1.
  guard lo >= -2L * a + 1L && hi <= 2L * a else { return -1 }
  let mut adjust = 0
  let mut steps = 0
  if increment < 0L {
    // Neither half-integer squares to an integer. The two decisions
    // on the integer difference N - m² are <= -m and > m.
    if hi <= -a - 1L {
      adjust = -1
    } else if lo >= a + 1L {
      adjust = 1
    } else if lo < -a || hi > a {
      return -1
    }
  } else {
    // Determine floor(sqrt(N)) and ceil(sqrt(N + delta)) by comparing
    // to m² and (m+1)². Since 0 < delta <= U <= 2 sqrt(N), the increase
    // of the real root is below one and the directed gap is 1 or 2.
    if hi <= 0L {
      adjust = -1
    } else if lo < 0L {
      return -1
    }
    let upper = if hi + increment <= 0L {
      0
    } else if lo + increment >= 0L && hi + increment <= 2L * a {
      1
    } else if lo + increment >= 2L * a + 3L {
      2
    } else {
      return -1
    }
    steps = upper - adjust
  }
  // Let the exact path handle a carry or borrow to another word.
  let low = work.unsafe_get(1)
  if (adjust < 0 && low == 0UL) ||
    (adjust > 0 && low == 0xffff_ffff_ffff_ffffUL) {
    return -1
  }
  for i = n - 1; i >= 0; i = i - 1 {
    root.unsafe_set(k + i, root.unsafe_get(i))
  }
  FixedArray::unsafe_blit(root, 0, work, 1, k)
  root.unsafe_set(0, low + adjust.to_int64().reinterpret_as_uint64())
  steps
}

///|
/// For N = value << scale, return floor(sqrt(N)) and the ceiling
/// of sqrt(N + 2^floor(bits(N)/2)). A failed projection asks the
/// interval caller to compute the exact remainder instead.
pub fn bin_coeff_sqrt_adjacent(value : Coeff, scale : Int32) -> (Coeff, Coeff)? {
  let limit = 256 * bin_coeff_short_division_max_words
  guard scale >= 0 &&
    scale <= limit &&
    !value.is_zero() &&
    value.bit_length() <= limit - scale else {
    return None
  }
  let bits = value.bit_length() + scale
  let p = bits - bits / 2
  guard p > 128 && p % 64 == 0 else { return None }
  let source = bin_coeff_words_shifted(value, scale, p / 32)
  let increment = if bits % 2 == 0 { 1L << 30 } else { 1L << 29 }
  let words = FixedArray::make(p / 64, 0UL)
  let steps = bin_coeff_sqrt_project(source, words, increment)
  guard steps > 0 else { return None }
  let low = bin_coeff_view(words, words.length())
  let step = steps.to_uint64()
  let first = words.unsafe_get(0) + step
  let high = if first < step {
    low.add(Coeff::from_uint64(step))
  } else {
    let upper = words.copy()
    upper.unsafe_set(0, first)
    bin_coeff_view(upper, upper.length())
  }
  Some((low, high))
}

///|
/// Return the same rounded root or packed root and two low bits as
/// bin_coeff_sqrt_scaled_rounded. The result is a fresh array whose
/// highest limb may be zero.
pub fn bin_words_sqrt_scaled_rounded(
  value : Coeff,
  scale : Int32,
  precision : Int32,
) -> FixedArray[UInt64] {
  // A full-word root of exactly the requested precision needs no
  // normalising shift. No caller needs the remainder in this case.
  let bits = value.bit_length() + scale
  let (root, remainder) = if bits > 256 &&
    precision == bits - bits / 2 &&
    precision % 64 == 0 &&
    !value.is_zero() {
    let limbs = precision / 32
    if precision <= 128 * bin_coeff_short_division_max_words {
      let source = bin_coeff_words_shifted(value, scale, limbs)
      let words = FixedArray::make(precision / 64, 0UL)
      if bin_coeff_sqrt_project(source, words, -1L) == 0 {
        return words
      }
    }
    let source = bin_coeff_words_shifted(value, scale, limbs)
    let (words, rest) = bin_coeff_sqrt_words_recursive(
      source,
      0,
      limbs,
      nearest_only=true,
    )
    if rest.length() == 0 {
      return words
    }
    (
      bin_coeff_from_words(words, words.length()),
      bin_coeff_from_words(rest, rest.length()),
    )
  } else {
    bin_coeff_sqrt_rem_scaled(value, scale)
  }
  let above_half = remainder.compare(root) > 0
  if root.bit_length() == precision {
    return bin_coeff_owned_words(
      if above_half {
        root.add(Coeff::one())
      } else {
        root
      },
    )
  }
  let low = if above_half {
    3UL
  } else if remainder.is_zero() {
    0UL
  } else {
    1UL
  }
  bin_words_shift2_or(root, low)
}

///|
/// `value * 4 + low` for `low < 4` as a fresh array (one limb more than the
/// value; the top limb may be zero).
fn bin_words_shift2_or(value : Coeff, low : UInt64) -> FixedArray[UInt64] {
  let len = value.used
  let words = value.words
  let result = FixedArray::make(len + 1, 0UL)
  let mut carry = low
  for index in 0..<len {
    let word = words.unsafe_get(index)
    result.unsafe_set(index, (word << 2) | carry)
    carry = word >> 62
  }
  result.unsafe_set(len, carry)
  result
}

///|
/// `value * 4 + low` for `low < 4`, built from the limbs without general `Coeff`
/// arithmetic (a shift and an addition of a general `Coeff` allocate several
/// temporaries, which costs more than the square root of a 128-bit radicand).
fn bin_coeff_shift2_or(value : Coeff, low : UInt64) -> Coeff {
  if value.used == 1 {
    let word = value.words.unsafe_get(0)
    return bin_coeff_inline(word >> 62, (word << 2) | low)
  }
  if value.used == 2 {
    let word = value.words.unsafe_get(0)
    let high = value.words.unsafe_get(1)
    let top = high >> 62
    let new_high = (high << 2) | (word >> 62)
    let new_low = (word << 2) | low
    if top == 0UL {
      return bin_coeff_inline(new_high, new_low)
    }
    return bin_coeff_view([new_low, new_high, top], 3)
  }
  let words = bin_words_shift2_or(value, low)
  bin_coeff_from_words(words, words.length())
}
