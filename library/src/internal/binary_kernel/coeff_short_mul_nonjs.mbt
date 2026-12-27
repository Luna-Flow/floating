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
/// 31 and 384 on native with the assembly rows, 20 and 192 with the C rows, 13
/// and 64 with the portable rows),
/// both operands within 64
/// bits of the precision (a narrower operand makes most of the rows zero, and
/// the exact product is cheap then).
pub fn bin_coeff_mul_short_ok(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> Bool {
  let limbs = bin_coeff_short_product_limbs(precision)
  limbs >= bin_coeff_short_product_min_limbs &&
  limbs <= bin_coeff_short_product_max_limbs &&
  left.bit_length() + 64 > precision &&
  right.bit_length() + 64 > precision &&
  left.bit_length() <= precision &&
  right.bit_length() <= precision
}

///|
/// The shared empty array that the array forms of the approximate kernels
/// return for "declined" (the caller then divides or multiplies exactly):
/// recognise it by `length() == 0`. It is never written.
pub let bin_decline_words : FixedArray[UInt64] = FixedArray::make(0, 0UL)

///|
/// An approximation `H` of the product `left * right` such that
/// `left * right = H * 2^(bits(left) + bits(right) - 64 m)` up to the bound
/// below, if its rounding to `precision` bits is certain; else
/// `Coeff::zero()` (the caller then multiplies exactly). Requires
/// `bin_coeff_mul_short_ok`; `m = bin_coeff_short_product_limbs(precision)`.
///
/// Error bound. Write B = 2^64 and scale = bits(left) + bits(right) - 64 m.
/// Keep just the terms a_j b_i B^(i+j) where i + j >= d,
/// for d = floor(scale/64) - 1. In the supported window scale >= 64.
/// Both bit lengths are at most 64(m-1), so d <= m-3.
/// Each omitted diagonal s has s+1 terms smaller than B^(s+2).
/// Their sum is below (d+1) B^(d+1), at most (d+1) 2^scale.
/// The retained sum divided by 2^scale and rounded down therefore
/// gives H <= left * right / 2^scale < H + d + 2 <= H + m + 1.
///
/// Rounding. Let `bits` be the bit length of `H` (`64 m` or one less) and
/// `s = bits - precision - 1 >= 62`. A grid point (a multiple of `2^s`: the
/// halfway and the representable points, the power of two at the top among
/// them) lies in `[H, H + m + 1]` unless `r = H mod 2^s` satisfies `r > 0` and
/// `2^s - 1 - r >= m + 1`. When it does not, the true product is strictly
/// between two grid points, the result is inexact, and its rounding in every
/// mode is that of `H`.
///
/// Array form: return H in the first m limbs, or bin_decline_words. The
/// array is fresh: no operand and no other value refers to it, and the caller
/// may keep, hand on or modify it. (`bin_coeff_mul_short` below returns the
/// same as a coefficient.)
///
/// Ownership of the result: if it is `Heap(words, len)`, `words` is an array
/// that no operand and no other value refers to (its length may exceed `len`),
/// which the caller may keep, hand on or modify. `Coeff::zero()` is the shared
/// constant that answers "declined"; recognise it with `is_zero()`.
pub fn bin_words_mul_short(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> FixedArray[UInt64] {
  let limbs = bin_coeff_short_product_limbs(precision)
  let scale = left.bit_length() + right.bit_length() - 64 * limbs
  guard scale >= 64 && left.0 is Heap(a, an) && right.0 is Heap(b, bn) else {
    return bin_decline_words
  }
  let drop = scale / 64 - 1
  guard drop < an && drop < bn else { return bin_decline_words }
  let width = an - drop + bn
  let product = FixedArray::make(width, 0UL)
  if width >= 4 * bin_coeff_words_karatsuba_cutoff {
    // A caller that bypassed the operand width check might have
    // no low part on one side. Decline before computing offsets.
    guard an > width / 2 && bn > width - width / 2 else {
      return bin_decline_words
    }
    bin_limbs_short_split(product, a, an, b, bn, drop)
  } else {
    bin_limbs_short(product, a, an, b, bn, drop)
  }
  // The rows already removed 64 * drop bits. Discard one guard limb and
  // scale % 64 more bits. Because 64 * (an + bn) >= 64 * limbs + scale,
  // the array has at least limbs + 1 words, or limbs + 2 when shift != 0.
  let shift = scale % 64
  if shift == 0 {
    for index in 0..<limbs {
      product.unsafe_set(index, product.unsafe_get(index + 1))
    }
  } else {
    let back = 64 - shift
    for index in 0..<limbs {
      let low = product.unsafe_get(index + 1) >> shift
      let high = product.unsafe_get(index + 2) << back
      product.unsafe_set(index, low | high)
    }
  }
  let top = product.unsafe_get(limbs - 1)
  // The high limb of H is nonzero.
  guard top != 0UL else { return bin_decline_words }
  let bits = (limbs - 1) * 64 + bin_coeff_u64_bits(top)
  let spacing_bits = bits - precision - 1
  if spacing_bits < 62 {
    return bin_decline_words
  }
  // r = H mod 2^spacing_bits must be nonzero and its complement at least
  // `limbs + 1`. H starts at `product[0]`.
  let words = spacing_bits / 64 + (if spacing_bits % 64 == 0 { 0 } else { 1 })
  let top_bits = spacing_bits - (words - 1) * 64
  let top_mask = if top_bits == 64 {
    0xFFFF_FFFF_FFFF_FFFFUL
  } else {
    (1UL << top_bits) - 1UL
  }
  let mut remainder_nonzero = false
  let mut complement_large = false
  for index in 0..<words {
    let raw = product.unsafe_get(index)
    let word = if index == words - 1 { raw & top_mask } else { raw }
    let full = if index == words - 1 {
      top_mask
    } else {
      0xFFFF_FFFF_FFFF_FFFFUL
    }
    if word != 0UL {
      remainder_nonzero = true
    }
    let complement = full - word
    if index == 0 {
      if complement >= (limbs + 1).to_uint64() {
        complement_large = true
      }
    } else if complement != 0UL {
      complement_large = true
    }
  }
  if !remainder_nonzero || !complement_large {
    return bin_decline_words
  }
  product
}

///|
/// `bin_words_mul_short` as a coefficient: `Coeff::zero()` when it declines,
/// else `H` of the first `bin_coeff_short_product_limbs(precision)` limbs of
/// the array, with the ownership of `bin_words_mul_short`.
pub fn bin_coeff_mul_short(
  left : Coeff,
  right : Coeff,
  precision : Int32,
) -> Coeff {
  let words = bin_words_mul_short(left, right, precision)
  if words.length() == 0 {
    Coeff::zero()
  } else {
    bin_coeff_from_words(words, bin_coeff_short_product_limbs(precision))
  }
}

///|
/// If the retained window is wide enough for two Karatsuba levels,
/// split its width as evenly as possible between two high parts. The low
/// lengths then sum to drop. All high-high terms are kept and all low-low
/// terms are discarded. The two remaining triangles use the original
/// diagonal cutoff and can only add to this exact central product.
///
/// With m extended limbs, an and bn are m-2 or m-1 and the window width
/// is m+1 to m+3. At the crossover both low parts are nonempty. The
/// high lengths differ by at most one at every recursive split, so the
/// product needs only the balanced scratch budget. The first level alone
/// supplies more than the larger high length, enough for either triangle.
fn bin_limbs_short_split(
  r : FixedArray[UInt64],
  a : FixedArray[UInt64],
  an : Int32,
  b : FixedArray[UInt64],
  bn : Int32,
  drop : Int32,
) -> Unit {
  let width = an - drop + bn
  let ah = width / 2
  let bh = width - ah
  let al = an - ah
  let bl = bn - bh
  let work = FixedArray::make(bin_coeff_words_scratch_len(bh), 0UL)
  bin_coeff_words_mul_scratch(r, 0, a, al, ah, b, bl, bh, work, 0)
  // The first row reads only an-drop words. Every later row reads
  // through the carry just written by its predecessor. A corner ends
  // at an-drop+bl = ah, but its addition can carry through all of r.
  work.fill(0UL, end=an - drop)
  bin_limbs_short(work, a, an, b, bl, drop)
  bin_coeff_words_add_into(r, 0, width, work, 0, ah)
  work.fill(0UL, end=bn - drop)
  bin_limbs_short(work, b, bn, a, al, drop)
  bin_coeff_words_add_into(r, 0, width, work, 0, bh)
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
