///|
/// Short product ("mulhigh", the basecase of Harvey and Zimmermann's ShortMul):
/// the high limbs of a product, without the products of the low limbs. For
/// the rounding of a product to `precision` bits only the top `precision + 2`
/// bits matter; when the approximation is far enough from a rounding boundary
/// it decides the rounding, else the exact product is formed as before.

///|
/// Limbs of the operands of a short product at `precision` bits: the limbs of
/// the precision plus one extra limb that carries the error of the
/// approximation below the rounding position.
pub fn bin_coeff_short_product_limbs(precision : Int32) -> Int32 {
  (precision + 63) / 64 + 1
}

///|
/// Whether `bin_coeff_mul_short` handles the product of `left` and `right` at
/// `precision` bits: a short product of `bin_coeff_short_product_min_limbs` to
/// `bin_coeff_short_product_max_limbs` limbs (the two limits of the target:
/// 31 and 384 on native with the assembly rows, 8 and 192 with the C rows, 13
/// and 64 with the portable rows),
/// both operands within 64
/// bits of the precision (a narrower operand makes most of the rows zero, and
/// the exact product is cheap then).
pub fn bin_coeff_mul_short_ok(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> Bool {
  bin_short_product_scale(left, right, precision) >= 64
}

///|
/// A nonnegative scale carries the operand bit lengths through the
/// width checks. Out-of-range operands ask for a full multiplication.
#inline
fn bin_short_product_scale(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> Int32 {
  let limbs = bin_coeff_short_product_limbs(precision)
  guard limbs >= bin_coeff_short_product_min_limbs &&
    limbs <= bin_coeff_short_product_max_limbs else {
    return -1
  }
  let lb = left.bit_length()
  let rb = right.bit_length()
  guard lb <= precision &&
    rb <= precision &&
    lb > precision - 64 &&
    rb > precision - 64 else {
    return -1
  }
  lb + rb - 64 * limbs
}

///|
/// The shared empty array that the array forms of the approximate kernels
/// return for "declined" (the caller then divides or multiplies exactly):
/// recognise it by `length() == 0`. It is never written.
pub let bin_decline_words : FixedArray[UInt64] = FixedArray::make(0, 0UL)

///|
/// Return the retained diagonals at their natural alignment, with
/// `drop = left.used + right.used - result.length()` implicit. The
/// product is approximated by `result * B^drop` for B = 2^64. The array
/// is fresh and the caller rounds it in place. An empty result asks for
/// an exact product. Reject ineligible operand widths before allocation.
/// Let m = bin_coeff_short_product_limbs(precision).
///
/// Error bound. Write B = 2^64 and scale = bits(left) + bits(right) - 64 m.
/// Keep terms a_j b_i B^(i+j) for i + j >= d, choosing d so
/// 32 <= alignment = scale - 64 d < 96. This leaves at least half a
/// guard word below the working precision without rounding both operands.
/// The omitted sum is less than (d+1) B^(d+1): row i < d discards
/// (a mod B^(d-i)) b_i B^i < B^(d+1). Thus H = floor(retained/2^scale)
/// underestimates the scaled product by less than
///   1 + (d+1) * 2^max(64-alignment, 0).
/// This bound fits a word even at the largest supported precision.
/// If the shorter window cannot decide, restore the high halves of
/// just the next diagonal. The resulting bound is 2 (see below).
///
/// Rounding. Let bits be the expected bit length of H (64 m or one
/// less) and spacing = bits - precision - 1 >= 62. Test both sides
/// of the cell between successive multiples of 2^spacing. These grid
/// points include halfway points, representable numbers and binade
/// boundaries. If H and H + error lie strictly inside the same cell,
/// the product is inexact and all modes round it as they round H.
///
///
/// Read at most two low words of H and the leading bit for this test.
/// The rounding pass is then the only pass that realigns the product.
pub fn bin_words_mul_short(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> FixedArray[UInt64] {
  let scale = bin_short_product_scale(left, right, precision)
  bin_short_diagonals(left, right, precision, scale)
}

///|
/// The coefficient oracle can exercise this primitive outside the
/// tuned dispatch window. Check the array bounds here in either case.
fn bin_short_diagonals(
  left : Coeff,
  right : Coeff,
  precision : Int32,
  scale : Int32,
) -> FixedArray[UInt64] {
  let limbs = bin_coeff_short_product_limbs(precision)
  let an = left.used
  let bn = right.used
  guard scale >= 64 && an >= 3 && bn >= 3 else { return bin_decline_words }
  let a = left.words
  let b = right.words
  let drop = (scale - 32) / 64
  guard drop < an && drop < bn else { return bin_decline_words }
  let width = an - drop + bn
  let product = FixedArray::make(width, 0UL)
  let mut overlap = 0
  if width >= 4 * bin_coeff_words_karatsuba_cutoff {
    // A caller that bypassed the operand width check might have
    // no low part on one side. Decline before computing offsets.
    guard an > width / 2 && bn > width - width / 2 else {
      return bin_decline_words
    }
    // For two Karatsuba levels the leading product count is
    // 9k^2/16 + (width-k)^2, minimized at k = 16 width/25.
    // Keep both halving steps balanced by rounding to four words.
    let k = 4 * ((4 * width + 12) / 25)
    if k < an && k < bn {
      overlap = 2 * k - width
    }
    if overlap == 0 || !bin_limbs_short_block(product, a, an, b, bn, drop, k) {
      bin_limbs_short_split(product, a, an, b, bn, drop, overlap~)
    }
  } else {
    bin_limbs_short(product, a, an, b, bn, drop)
  }
  let alignment = scale - 64 * drop
  // In raw product units every rounding boundary is a multiple
  // of 2^(alignment + 62). Inspect a finer grid of just 30 bits
  // above max(alignment, 64). Its cell is no larger, even at
  // alignment = 32. Flooring to this unit loses less than one
  // unit, and the omitted triangle contributes less than drop+1.
  // A nonzero residue this far below the next finer point thus
  // certifies both the raw product and its scaled form H.
  let residue = (product.unsafe_get(1) >> Int32::max(0, alignment - 64)) &
    0x3fff_ffffUL
  if residue - 1UL < 0x3fff_ffffUL - (drop + 1).to_uint64() {
    return product
  }
  // A hit on the finer grid need not be near a true boundary.
  let error = 1UL + ((drop + 1).to_uint64() << Int32::max(0, 64 - alignment))
  if bin_short_product_certain(product, limbs, precision, alignment, error) {
    return product
  }
  if alignment < 64 {
    bin_short_restore_diagonal(
      product,
      a,
      b,
      drop,
      an - (width + overlap) / 2,
      overlap,
    )
    if bin_short_product_certain(product, limbs, precision, alignment, 2UL) {
      return product
    }
  }
  bin_decline_words
}

///|
fn bin_short_product_certain(
  product : FixedArray[UInt64],
  limbs : Int32,
  precision : Int32,
  alignment : Int32,
  error : UInt64,
) -> Bool {
  let first = alignment >> 6
  let shift = alignment & 63
  let top = limbs + ((alignment - 1) >> 6)
  let leading = (alignment - 1) & 63
  let bits = 64 * limbs -
    1 +
    ((product.unsafe_get(top) >> leading) & 1UL).to_int()
  let spacing = bits - precision - 1
  guard spacing >= 62 && spacing < 128 else { return false }
  let low = bin_short_guard_word(product, first, shift)
  if spacing > 64 {
    let mask = (1UL << (spacing - 64)) - 1UL
    let high = bin_short_guard_word(product, first + 1, shift) & mask
    (low | high) != 0UL && (high != mask || low.lnot() >= error)
  } else {
    let mask = 0xffff_ffff_ffff_ffffUL >> (64 - spacing)
    let r = low & mask
    r > 0UL && mask - r >= error
  }
}

///|
/// The d high halves at i+j=d-1 contribute directly to word zero.
/// Their low halves and all lower diagonals together are smaller
/// than 2d B^d, less than 2^scale since 2d < 2^32. Flooring the
/// scaled approximation therefore leaves an error strictly below 2.
/// Every addend is nonnegative and the exact product fits the window.
fn bin_short_restore_diagonal(
  product : FixedArray[UInt64],
  a : FixedArray[UInt64],
  b : FixedArray[UInt64],
  drop : Int32,
  start : Int32,
  overlap : Int32,
) -> Unit {
  let mut word = product[0]
  let mut carry = 0UL
  // The central square has already contributed the high halves
  // for start <= i < start + overlap. Never add them a second time.
  for j in 0..<(drop - overlap) {
    let i = if j < start { j } else { j + overlap }
    let high = bin_coeff_mul_high(a.unsafe_get(i), b.unsafe_get(drop - 1 - i))
    word += high
    if word < high {
      carry += 1UL
    }
  }
  product[0] = word
  let mut i = 1
  while carry != 0UL {
    let next = product[i] + carry
    product[i] = next
    carry = if next < carry { 1UL } else { 0UL }
    i += 1
  }
}

///|
#inline
fn bin_short_guard_word(
  product : FixedArray[UInt64],
  index : Int32,
  shift : Int32,
) -> UInt64 {
  let word = product.unsafe_get(index)
  if shift == 0 {
    word
  } else {
    (word >> shift) | (product.unsafe_get(index + 1) << (64 - shift))
  }
}

///|
/// Materialize the scaled approximation H for coefficient callers.
pub fn bin_coeff_mul_short(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> Coeff {
  let scale = left.bit_length() +
    right.bit_length() -
    64 * bin_coeff_short_product_limbs(precision)
  let words = bin_short_diagonals(left, right, precision, scale)
  if words.length() == 0 {
    Coeff::zero()
  } else {
    let drop = left.used + right.used - words.length()
    bin_coeff_from_words(words, words.length()).shift_right(scale - 64 * drop)
  }
}

///|
/// A central rectangle of width ah + bh = width + overlap
/// contains every required central term. Floor its product after
/// dropping overlap words. The added low terms are nonnegative,
/// so the result is between the pure triangle and the exact product.
/// The two outside corners still use the original cutoff. Their
/// first rows each need just a few zeroed words of the scratch.
fn bin_limbs_short_split(
  r : FixedArray[UInt64],
  a : FixedArray[UInt64],
  an : Int32,
  b : FixedArray[UInt64],
  bn : Int32,
  drop : Int32,
  overlap~ : Int32 = 0,
) -> Unit {
  let width = an - drop + bn
  let full = width + overlap
  let ah = full / 2
  let bh = full - ah
  let al = an - ah
  let bl = bn - bh
  let extra = if overlap == 0 { 0 } else { full }
  let work = FixedArray::make(extra + bin_coeff_words_scratch_len(bh), 0UL)
  if overlap == 0 {
    bin_coeff_words_mul_scratch(r, 0, a, al, ah, b, bl, bh, work, 0)
  } else {
    bin_coeff_words_mul_scratch(work, 0, a, al, ah, b, bl, bh, work, full)
    FixedArray::unsafe_blit(r, 0, work, overlap, width)
  }
  work.fill(0UL, end=an - drop)
  bin_limbs_short(work, a, an, b, bl, drop)
  bin_coeff_words_add_into(r, 0, width, work, 0, width - bh)
  work.fill(0UL, end=bn - drop)
  bin_limbs_short(work, b, bn, a, al, drop)
  bin_coeff_words_add_into(r, 0, width, work, 0, width - ah)
}

///|
/// A row uses an - max(drop-i, 0) input words and writes its carry
/// at an-drop+i. The row count bn may be smaller than drop.
#inline
fn bin_limbs_check_short(
  r : FixedArray[UInt64],
  a : FixedArray[UInt64],
  an : Int32,
  b : FixedArray[UInt64],
  bn : Int32,
  drop : Int32,
) -> Unit {
  // Both sources and the destination start at offset zero. Compare
  // lengths by subtraction to avoid overflowing an - drop + bn.
  guard drop >= 0 &&
    drop < an &&
    bn > 0 &&
    an <= a.length() &&
    bn <= b.length() &&
    an - drop <= r.length() - bn &&
    !physical_equal(r, a) &&
    !physical_equal(r, b) else {
    abort("binary_kernel invalid short product")
  }
}

///|
/// Accumulate the terms with i + j >= drop. Only the first an-drop words
/// need to be zero on entry. Require 0 <= drop < an and bn > 0.
/// Row i ends at an + i - drop, one word beyond the previous carry.
fn bin_limbs_short_portable(
  r : FixedArray[UInt64],
  a : FixedArray[UInt64],
  an : Int32,
  b : FixedArray[UInt64],
  bn : Int32,
  drop : Int32,
) -> Unit {
  bin_limbs_check_short(r, a, an, b, bn, drop)
  for i in 0..<bn {
    let ao = Int32::max(0, drop - i)
    let ro = Int32::max(0, i - drop)
    let carry = bin_limbs_addmul_1_portable(
      r,
      ro,
      a,
      ao,
      an - ao,
      b.unsafe_get(i),
    )
    r.unsafe_set(an + i - drop, carry)
  }
}
