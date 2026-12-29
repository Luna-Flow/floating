///|
/// Tests of the C and assembly row primitives of `luna_limbs.c`, called
/// directly (so they do not depend on the `LUNA_FLOATING_PORTABLE` switch), and
/// of the wrappers. Native only. The expected value of every row is the
/// statement of the row in core `BigInt` arithmetic (`bin_limbs_check_row`,
/// `bin_limbs_check_product`, `bin_limbs_check_square`): the portable loops are
/// no longer the reference, so a contract wrong in the C row and in the portable
/// row alike is seen here.

///|
fn bin_limbs_pattern(count : Int32, seed : UInt64) -> FixedArray[UInt64] {
  let edge = [
    0UL, 1UL, 2UL, 0xffff_ffffUL, 0x1_0000_0000UL, 0x7fff_ffff_ffff_ffffUL, 0x8000_0000_0000_0000UL,
    0xffff_ffff_0000_0000UL, 0xffff_ffff_ffff_fffeUL, 0xffff_ffff_ffff_ffffUL,
  ]
  let mut state = seed
  FixedArray::makei(count, _ => {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    let mixed = state ^ (state >> 29)
    if (mixed & 3UL) == 0UL {
      edge[((mixed >> 8).to_int() & 0x7fff_ffff) % edge.length()]
    } else {
      mixed
    }
  })
}

///|
fn bin_limbs_copy(source : FixedArray[UInt64]) -> FixedArray[UInt64] {
  FixedArray::makei(source.length(), index => source[index])
}

///|
fn bin_limbs_tier_name() -> String {
  match bin_limbs_mode {
    0 => "portable"
    1 => "c"
    _ => "asm"
  }
}

///|
// oracle: A
// source: written out: on Apple arm64 without an override the tier is the assembly tier (name "asm", tier number 1), so a silent fallback to the C rows fails
// shares: luna_limbs_expects_asm and luna_limbs_override_set (the platform condition), bin_limbs_tier_name and luna_limbs_tier (the code under test)
test "the assembly tier is active on Apple arm64 unless an override is set" {
  if luna_limbs_expects_asm() == 1 && luna_limbs_override_set() == 0 {
    // a silent fallback to the C rows must fail here, not skip
    assert_eq(bin_limbs_tier_name(), "asm")
    assert_eq(luna_limbs_tier(), 1)
  }
}

///|
// oracle: S
// source: no expected value: the block prints the build facts of the limb tier (compiler, architecture, tier) for the log and asserts nothing
// shares: println prints the build facts that luna_limbs_cc_id, luna_limbs_arch_id, luna_limbs_has_int128, luna_limbs_cpu_features, luna_limbs_tier, luna_limbs_override_set, bin_limbs_mode and bin_limbs_tier_name return; nothing is asserted, so there is no oracle and nothing is shared
test "the log names the compiler and the product branch of the stub" {
  println(
    "luna_limbs: cc_id=\{luna_limbs_cc_id()} (1 clang, 2 gcc, 3 msvc, 4 tcc) arch_id=\{luna_limbs_arch_id()} (1 x86-64, 2 arm64) int128=\{luna_limbs_has_int128()} cpu_features=\{luna_limbs_cpu_features()} (bit 0 BMI2, bit 1 ADX) tier=\{bin_limbs_tier_name()} (mode \{bin_limbs_mode}) asm_compiled_in=\{luna_limbs_tier()} override=\{luna_limbs_override_set()}",
  )
}

///|
/// Which implementation a check calls: 0 the C rows, 1 the assembly rows, 2 the
/// wrappers of `coeff_limbs_native.mbt`.
fn bin_limbs_call_row(
  entry : Int32,
  kind : Int32,
  r : FixedArray[UInt64],
  ro : Int32,
  a : FixedArray[UInt64],
  ao : Int32,
  n : Int32,
  b : UInt64,
) -> UInt64 {
  match (entry, kind) {
    (0, 0) => luna_mul_1(r, ro, a, ao, n, b)
    (0, 1) => luna_addmul_1(r, ro, a, ao, n, b)
    (0, _) => luna_submul_1(r, ro, a, ao, n, b)
    (1, 0) => luna_mul_1_asm(r, ro, a, ao, n, b)
    (1, 1) => luna_addmul_1_asm(r, ro, a, ao, n, b)
    (1, _) => luna_submul_1_asm(r, ro, a, ao, n, b)
    (_, 0) => bin_limbs_mul_1(r, ro, a, ao, n, b)
    (_, 1) => bin_limbs_addmul_1(r, ro, a, ao, n, b)
    (_, _) => bin_limbs_submul_1(r, ro, a, ao, n, b)
  }
}

///|
/// The limbs of `r` outside `[lo, lo + count)` are those of `before`.
fn bin_limbs_check_outside(
  before : FixedArray[UInt64],
  r : FixedArray[UInt64],
  lo : Int32,
  count : Int32,
) -> Unit raise {
  for index in 0..<r.length() {
    if index < lo || index >= lo + count {
      assert_eq(r[index], before[index])
    }
  }
}

///|
/// One row `kind` (0 mul_1, 1 addmul_1, 2 submul_1) through `entry`: with
/// `T = a b` (mul_1), `r + a b` (addmul_1) or `r - a b` (submul_1) over the
/// integers of the row, the row left in `r` and the carry limb satisfy
/// `r_new + carry 2^(64 n) = T` for the first two and
/// `r_new = T + carry 2^(64 n)` for submul_1 (the carry limb and the borrow
/// folded together, as `bin_limbs_submul_1_portable` documents), and the limbs
/// outside the row do not change. For forward overlap by d > 0,
/// each source limb is either untouched or last written d steps before
/// it is read. Thus the consumed source is the final source slice. The
/// equation determines the output uniquely: modulo B^n, B = 2^64,
/// the coefficient of r_new is 1 +/- b B^d, which is odd.
fn bin_limbs_check_row(
  entry : Int32,
  kind : Int32,
  r : FixedArray[UInt64],
  ro : Int32,
  a : FixedArray[UInt64],
  ao : Int32,
  n : Int32,
  b : UInt64,
) -> Unit raise {
  let before = bin_limbs_copy(r)
  let a_before = bin_limbs_copy(a)
  let modulus = BigInt::from_int(1) << (64 * n)
  let carry = bin_limbs_call_row(entry, kind, r, ro, a, ao, n, b)
  let source = if ro > ao && ro - ao < n && physical_equal(r, a) {
    a
  } else {
    a_before
  }
  let product = bin_limbs_big(source, ao, n) * BigInt::from_uint64(b)
  let old_row = bin_limbs_big(before, ro, n)
  let total = match kind {
    0 => product
    1 => old_row + product
    _ => old_row - product
  }
  let new_row = bin_limbs_big(r, ro, n)
  let carry_part = BigInt::from_uint64(carry) * modulus
  if kind == 2 {
    assert_eq(new_row, total + carry_part)
  } else {
    assert_eq(new_row + carry_part, total)
  }
  bin_limbs_check_outside(before, r, ro, n)
}

///|
/// `r[ro ..< ro + an + bn] = a b` through `entry` (0 C, 1 assembly, 2 wrapper),
/// all `an + bn` limbs written, the others unchanged.
fn bin_limbs_check_product(
  entry : Int32,
  r : FixedArray[UInt64],
  ro : Int32,
  a : FixedArray[UInt64],
  ao : Int32,
  an : Int32,
  b : FixedArray[UInt64],
  bo : Int32,
  bn : Int32,
) -> Unit raise {
  let before = bin_limbs_copy(r)
  let expected = bin_limbs_big(a, ao, an) * bin_limbs_big(b, bo, bn)
  match entry {
    0 => luna_school(r, ro, a, ao, an, b, bo, bn)
    1 => luna_school_asm(r, ro, a, ao, an, b, bo, bn)
    _ => bin_limbs_school(r, ro, a, ao, an, b, bo, bn)
  }
  assert_eq(bin_limbs_big(r, ro, an + bn), expected)
  bin_limbs_check_outside(before, r, ro, an + bn)
}

///|
/// `r[ro ..< ro + 2 len] = s^2` through `entry`, the others unchanged.
fn bin_limbs_check_square(
  entry : Int32,
  r : FixedArray[UInt64],
  ro : Int32,
  s : FixedArray[UInt64],
  so : Int32,
  len : Int32,
) -> Unit raise {
  let before = bin_limbs_copy(r)
  let value = bin_limbs_big(s, so, len)
  match entry {
    0 => luna_sqr_school(r, ro, s, so, len)
    1 => luna_sqr_school_asm(r, ro, s, so, len)
    _ => bin_limbs_sqr_school(r, ro, s, so, len)
  }
  assert_eq(bin_limbs_big(r, ro, 2 * len), value * value)
  bin_limbs_check_outside(before, r, ro, 2 * len)
}

///|
fn bin_limbs_rows_scan(entry : Int32) -> Unit raise {
  let mut cases = 0
  for n in 0..<=200 {
    for round in 0..<6 {
      let seed = (n * 7 + round).to_uint64() + 1UL
      let a = bin_limbs_pattern(n + 3, seed)
      let base = bin_limbs_pattern(n + 3, seed * 31UL)
      let b = bin_limbs_pattern(1, seed * 131UL)[0]
      for factor in [b, 0UL, 1UL, 0xffff_ffff_ffff_ffffUL] {
        bin_limbs_check_row(entry, 0, bin_limbs_copy(base), 1, a, 2, n, factor)
        bin_limbs_check_row(entry, 1, bin_limbs_copy(base), 2, a, 1, n, factor)
        bin_limbs_check_row(entry, 2, bin_limbs_copy(base), 0, a, 0, n, factor)
        cases += 1
      }
    }
  }
  assert_eq(cases, 201 * 6 * 4)
}

///|
fn bin_limbs_rows_max_carry(entry : Int32) -> Unit raise {
  for n in 1..<=70 {
    let ones = FixedArray::make(n + 1, 0xffff_ffff_ffff_ffffUL)
    for position in 0..<n {
      for filler in [0UL, 0xffff_ffff_ffff_ffffUL] {
        let r = FixedArray::make(n + 1, filler)
        r[position] = 1UL - filler
        for factor in [0xffff_ffff_ffff_ffffUL, 1UL, 0x8000_0000_0000_0000UL] {
          bin_limbs_check_row(entry, 1, r, 0, ones, 0, n, factor)
          bin_limbs_check_row(entry, 2, r, 0, ones, 0, n, factor)
        }
      }
    }
  }
}

///|
fn bin_limbs_rows_aliased(entry : Int32) -> Unit raise {
  for n in 1..<=100 {
    let base = bin_limbs_pattern(n + 1, n.to_uint64() + 99UL)
    for factor in [0xffff_ffff_ffff_ffffUL, 3UL, 0UL] {
      let x = bin_limbs_copy(base)
      bin_limbs_check_row(entry, 1, x, 0, x, 0, n, factor)
      bin_limbs_check_row(entry, 2, x, 0, x, 0, n, factor)
      // the same array at different, disjoint ranges
      let y = bin_limbs_pattern(2 * n + 2, n.to_uint64() + 5UL)
      bin_limbs_check_row(entry, 1, y, n + 1, y, 0, n, factor)
    }
  }
}

///|
fn bin_limbs_rows_products(entry : Int32) -> Unit raise {
  let lengths = [1, 2, 3, 7, 8, 9, 15, 16, 17, 31, 32, 33, 64, 100]
  let mut cases = 0
  for an in lengths {
    for bn in lengths {
      for round in 0..<3 {
        let seed = (an * 1000 + bn * 10 + round).to_uint64()
        let a = bin_limbs_pattern(an + 4, seed + 1UL)
        let b = bin_limbs_pattern(bn + 4, seed + 2UL)
        let r = bin_limbs_pattern(an + bn + 5, seed + 3UL)
        bin_limbs_check_product(entry, r, 2, a, 3, an, b, 1, bn)
        cases += 1
      }
    }
  }
  for len in 1..<=130 {
    for round in 0..<3 {
      let s = bin_limbs_pattern(
        len + 2,
        len.to_uint64() * 17UL + round.to_uint64(),
      )
      let r = bin_limbs_pattern(2 * len + 3, 5UL + round.to_uint64())
      bin_limbs_check_square(entry, r, 1, s, 2, len)
      cases += 1
    }
  }
  assert_eq(cases, 14 * 14 * 3 + 130 * 3)
  // all-ones operands: every column carries
  for len in 1..<=70 {
    let ones = FixedArray::make(len, 0xffff_ffff_ffff_ffffUL)
    bin_limbs_check_product(
      entry,
      FixedArray::make(2 * len, 7UL),
      0,
      ones,
      0,
      len,
      ones,
      0,
      len,
    )
    bin_limbs_check_square(
      entry,
      FixedArray::make(2 * len, 7UL),
      0,
      ones,
      0,
      len,
    )
  }
}

///|
fn bin_limbs_rows_offsets(entry : Int32) -> Unit raise {
  for n in 0..<=70 {
    for ro in 0..<4 {
      for ao in 0..<4 {
        let a = bin_limbs_pattern(
          n + 8,
          (n * 16 + ro * 4 + ao).to_uint64() + 1UL,
        )
        let base = bin_limbs_pattern(
          n + 8,
          (n * 16 + ro * 4 + ao).to_uint64() * 7UL + 3UL,
        )
        for b in [0xffff_ffff_ffff_ffffUL, 0x8000_0000_0000_0001UL, 1UL, 0UL] {
          let r = bin_limbs_copy(base)
          bin_limbs_check_row(entry, 0, r, ro, a, ao, n, b)
          bin_limbs_check_row(entry, 1, r, ro, a, ao, n, b)
          bin_limbs_check_row(entry, 2, r, ro, a, ao, n, b)
        }
      }
    }
  }
}

///|
fn bin_limbs_rows_ripple(entry : Int32) -> Unit raise {
  for n in 1..<=200 {
    let ones = FixedArray::make(n + 1, 0xffff_ffff_ffff_ffffUL)
    for fill in [0xffff_ffff_ffff_ffffUL, 0UL, 1UL] {
      let r = FixedArray::make(n + 1, fill)
      for b in [0xffff_ffff_ffff_ffffUL, 1UL, 2UL] {
        bin_limbs_check_row(entry, 1, r, 0, ones, 0, n, b)
        bin_limbs_check_row(entry, 2, r, 0, ones, 0, n, b)
      }
    }
  }
}

///|
// oracle: B
// source: core BigInt arithmetic (a separate implementation) on the integers of the rows: a b, r + a b and r - a b over the limbs of the row, the carry limb from the equation r_new + carry 2^(64 n) = total, the limbs outside the row unchanged; replaces the comparison with the portable rows (level C: the portable rows are the contract the C rows were written from)
// shares: bin_limbs_pattern (the operands only, never the expected value) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (limbs to BigInt by shift and addition of core; level A in "bin_limbs_big reads the limbs least significant first"); the portable rows are not used
test "mul_1, addmul_1 and submul_1 in C equal the portable rows" {
  bin_limbs_rows_scan(0)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows (see "mul_1, addmul_1 and submul_1 in C equal the portable rows"), r and a every limb 2^64 - 1 or 0/1 with the carry at every position
// shares: bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "rows with the maximum carry at every position" {
  bin_limbs_rows_max_carry(0)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows, the row read before the call from a snapshot of the array (r and a the same range, or different ranges of one array)
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "rows with r and a the same range of one array" {
  bin_limbs_rows_aliased(0)
}

///|
// oracle: A
// source: with a one-word forward displacement and multiplier one, each
// output becomes the next input. Starting with 1, the outputs repeat 1,
// add the next original word to the previous output, or subtract the
// previous output from the next original word. All carries are zero.
// shares: bin_limbs_call_row dispatches the operation under test.
test "four-word rows see earlier writes to the same array" {
  for entry in 0..<3 {
    for
      (kind, want) in [
        (0, [1UL, 1UL, 1UL, 1UL, 1UL]),
        (1, [1UL, 3UL, 6UL, 10UL, 15UL]),
        (2, [1UL, 1UL, 2UL, 2UL, 3UL]),
      ] {
      let words : FixedArray[UInt64] = [1UL, 2UL, 3UL, 4UL, 5UL]
      let carry = bin_limbs_call_row(entry, kind, words, 1, words, 0, 4, 1UL)
      assert_eq(carry, 0UL)
      for i in 0..<words.length() {
        assert_eq(words[i], want[i])
      }
    }
  }
}

///|
// oracle: B
// source: the core BigInt row equation in bin_limbs_check_row. A forward
// overlap reads exactly the final source slice. The equation has a unique
// solution for the output and carry. Cover every scalar head, up to three
// assembly blocks, both directions and writes spanning block boundaries.
// shares: bin_limbs_pattern and bin_limbs_copy build inputs. The check reads
// limb arrays through bin_limbs_big and uses physical_equal for identity.
// primitives: bin_limbs_big has a level A positional test. Integer arithmetic
// is from core BigInt and the four-limb examples above are literal oracles.
test "shifted rows preserve sequential results, carries and outside limbs" {
  for n in 0..<=15 {
    let base = bin_limbs_pattern(n + 7, 101UL + n.to_uint64())
    for delta in -5..<=5 {
      let ro = 1 + Int32::max(0, delta)
      let ao = 1 + Int32::max(0, -delta)
      for entry in 0..<3 {
        for kind in 0..<3 {
          for b in [3UL, 0xffff_ffff_ffff_ffffUL] {
            let words = bin_limbs_copy(base)
            bin_limbs_check_row(entry, kind, words, ro, words, ao, n, b)
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: core BigInt arithmetic: the product of the two integers of the operand limbs for school, the square for sqr_school, all limbs of the result row written, the others unchanged; the all-ones operands are the extreme columns
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "school and square in C equal the portable products" {
  bin_limbs_rows_products(0)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows (see "mul_1, addmul_1 and submul_1 in C equal the portable rows"), assembly entry
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "mul_1, addmul_1 and submul_1 in assembly equal the portable rows (assembly entry)" {
  bin_limbs_rows_scan(1)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows, carry at every position, assembly entry
// shares: bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "rows with the maximum carry at every position (assembly entry)" {
  bin_limbs_rows_max_carry(1)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows, r and a one array, assembly entry
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "rows with r and a the same range of one array (assembly entry)" {
  bin_limbs_rows_aliased(1)
}

///|
// oracle: B
// source: core BigInt arithmetic: product and square of the integers of the operand limbs, assembly entry
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "school and square in assembly equal the portable products (assembly entry)" {
  bin_limbs_rows_products(1)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows at the offsets 0 to 3 of r and of a and lengths 0 to 70, assembly entry
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "assembly rows equal the portable rows for every offset and length" {
  bin_limbs_rows_offsets(1)
}

///|
// oracle: B
// source: core BigInt arithmetic on the integers of the rows, all-ones operand rows of 1 to 200 limbs (the carry runs the whole row), assembly entry
// shares: bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "assembly rows with all-ones operands and a carry rippling the whole row" {
  bin_limbs_rows_ripple(1)
}

///|
// oracle: B
// source: core BigInt arithmetic: the product of the integers of the operand limbs (lengths 1 to 120, offsets 3, 1 and 4), through the wrapper `bin_limbs_school` in the state of the limb tier the test runs in
// shares: bin_limbs_pattern (the operands only) and bin_limbs_copy (the snapshot of the arrays before the call) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "the wrappers equal the portable rows on random lengths and offsets" {
  for n in 1..<=120 {
    let a = bin_limbs_pattern(n + 5, n.to_uint64() * 3UL)
    let b = bin_limbs_pattern(n + 5, n.to_uint64() * 5UL)
    let r = bin_limbs_pattern(2 * n + 6, n.to_uint64())
    bin_limbs_check_product(2, r, 3, a, 1, n, b, 4, n)
  }
}

///|
/// The window row called through the two C entry points directly (the wrapper
/// `bin_limbs_window_combine` sends short windows to the portable body and
/// windows below `bin_limbs_window_asm_min_count` to the C body, so these
/// runners pin each body): the C interior and the assembly interior.
fn window_run_c(
  words : FixedArray[UInt64],
  count : Int32,
  x : FixedArray[UInt64],
  x_len : Int32,
  x_word_shift : Int32,
  x_bit_shift : Int32,
  y : FixedArray[UInt64],
  y_len : Int32,
  y_word_shift : Int32,
  y_bit_shift : Int32,
  subtract : Bool,
  carry_in : UInt64,
) -> UInt64 {
  bin_limbs_window_check(
    words, count, x, x_len, x_word_shift, x_bit_shift, y, y_len, y_word_shift, y_bit_shift,
  )
  luna_window_combine(
    words,
    count,
    x,
    x_len,
    x_word_shift,
    x_bit_shift,
    y,
    y_len,
    y_word_shift,
    y_bit_shift,
    if subtract {
      1
    } else {
      0
    },
    carry_in,
  )
}

///|
fn window_run_asm(
  words : FixedArray[UInt64],
  count : Int32,
  x : FixedArray[UInt64],
  x_len : Int32,
  x_word_shift : Int32,
  x_bit_shift : Int32,
  y : FixedArray[UInt64],
  y_len : Int32,
  y_word_shift : Int32,
  y_bit_shift : Int32,
  subtract : Bool,
  carry_in : UInt64,
) -> UInt64 {
  bin_limbs_window_check(
    words, count, x, x_len, x_word_shift, x_bit_shift, y, y_len, y_word_shift, y_bit_shift,
  )
  luna_window_combine_asm(
    words,
    count,
    x,
    x_len,
    x_word_shift,
    x_bit_shift,
    y,
    y_len,
    y_word_shift,
    y_bit_shift,
    if subtract {
      1
    } else {
      0
    },
    carry_in,
  )
}

///|
// oracle: E
// source: the previous loop of `binary_coeff_fast_add_parts` (`window_combine_reference` in coeff_words_nonjs_wbtest.mbt) on random lengths 1 to 40, every bit shift, word shifts, add and subtract, carry in 0 and 1, special limbs; the C body
// shares: window_check_all and window_test_array (the operands only)
// underneath: level A, the block "oracle: window rows, C body and assembly body called directly, equal x + (y xor mask) + carry" below (CPython integers) on the same row
test "the window row, C body called directly, equals the previous loop" {
  window_check_all(window_run_c, 0x9E3779B97F4A7C15UL)
}

///|
// oracle: E
// source: the previous loop of `binary_coeff_fast_add_parts` (`window_combine_reference`) on the same geometry as the C body block; the assembly body
// shares: window_check_all and window_test_array (the operands only)
// underneath: level A, the block "oracle: window rows, C body and assembly body called directly, equal x + (y xor mask) + carry" below (CPython integers) on the same row
test "the window row, assembly body called directly, equals the previous loop" {
  window_check_all(window_run_asm, 0xC2B2AE3D27D4EB4FUL)
}

///|
// oracle: E
// source: the previous loop (`window_combine_reference`), interior lengths 0 to 9 with a tail of 0, 1 or 5 limbs: no block, one block, each remainder 0 to 3 after one and after two blocks, the first block at limb 0 (word shifts -1) and the last block at the last limb; all-ones limbs with carry in (the carry through every limb and block boundary), the borrow of a subtraction, every combination of shifted and unshifted operands, no second operand; the C and the assembly body
// shares: window_check_one and window_test_array (the operands only)
// underneath: level A, the block "oracle: window rows, C body and assembly body called directly, equal x + (y xor mask) + carry" below (CPython integers) on the same row
test "the window row, assembly body: interior lengths 0 to 9, first block at limb 0, last block at the last limb, carries through every limb" {
  let random = { words_state: 0x1F83D9ABFB41BD6BUL, }
  let runs = [window_run_c, window_run_asm]
  for run in runs {
    for interior in 0..<=9 {
      for tail in [0, 1, 5] {
        let count = interior + tail
        for y_len_kind in [0, 1] {
          for x_shift in [0, 13, 63] {
            for y_shift in [0, 13, 31] {
              for subtract in [false, true] {
                for carry_in in [0UL, 1UL] {
                  for pattern in [0, 1, 2] {
                    let x = window_test_array(random, interior + 1, pattern)
                    let y = window_test_array(
                      random,
                      interior + 1,
                      1 - pattern % 2,
                    )
                    window_check_one(
                      run,
                      count,
                      x,
                      -1,
                      x_shift,
                      y,
                      if y_len_kind == 0 {
                        0
                      } else {
                        interior + 1
                      },
                      -1,
                      y_shift,
                      subtract,
                      carry_in,
                    )
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}

///|
// oracle: E
// source: the previous loop (`window_combine_reference`) at the switch of the assembly tier: windows of 20 to 40 limbs (below, at and above `bin_limbs_window_asm_min_count` = 24: 23, 24 and 25 by name, and every block remainder 0 to 3 after the head limb), all four shift combinations, add and subtract, carry in 0 and 1, through the wrapper (which selects the body) and the three bodies directly: portable, C, assembly
// shares: window_check_one and window_test_array (the operands only)
// underneath: level A, the block "oracle: window rows, C body and assembly body called directly, equal x + (y xor mask) + carry" below (CPython integers) on the same row
test "the window row at the switch to the assembly interior: 20 to 40 limbs, all three bodies and the wrapper" {
  let random = { words_state: 0x6A09E667F3BCC908UL, }
  let runs = [
    bin_limbs_window_combine, bin_limbs_window_combine_portable, window_run_c, window_run_asm,
  ]
  for run in runs {
    for count in 20..<=40 {
      for x_ws in [0, 1, 3] {
        for y_ws in [-1, 0, 2] {
          for x_shift in [0, 29, 63] {
            for y_shift in [0, 1, 40] {
              for subtract in [false, true] {
                for carry_in in [0UL, 1UL] {
                  for pattern in [0, 1, 5] {
                    let x = window_test_array(random, count + 2, pattern)
                    let y = window_test_array(
                      random,
                      count + 1,
                      (pattern + 1) % 6,
                    )
                    window_check_one(
                      run,
                      count,
                      x,
                      x_ws,
                      x_shift,
                      y,
                      y.length(),
                      y_ws,
                      y_shift,
                      subtract,
                      carry_in,
                    )
                    window_check_one(
                      run, count, x, x_ws, x_shift, y, 0, y_ws, 0, subtract, carry_in,
                    )
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: the rows of `coeff_window_oracle_rows_wbtest.mbt` (tools/kernel_oracle.py, CPython integers: x_window + (y_window xor mask) + carry), the same rows as the block above, through the two C entry points directly (the wrapper sends short windows to the portable body and the C body below 24 limbs, so the wrapper alone does not pin the assembly interior at the lengths of its own rows)
// shares: window_oracle_run_with, limbs_oracle_array and limbs_oracle_digest (the operands and the digest of the result only, never the expected value)
test "oracle: window rows, C body and assembly body called directly, equal x + (y xor mask) + carry" {
  let rows = oracle_rows(window_oracle_table)
  for row in rows {
    window_oracle_run_with(row, window_run_c)
    window_oracle_run_with(row, window_run_asm)
  }
  assert_true(rows.length() > 500)
}

///|
// oracle: B
// source: Core BigInt forms (X << d) +/- Y before dividing by 2^q.
// Add 2^(64*n+q) before a right shift to make even a negative result
// positive without changing its low n output words. Compare the C and
// portable rows separately, including coincident inputs and unused limbs.
// shares: bin_limbs_pattern builds inputs. bin_limbs_big reads arrays.
// primitives: core BigInt shifts and arithmetic. The conversion from
// words has a level A oracle in "bin_limbs_big reads the limbs least significant first".
test "equal window rows preserve every alignment, spill and borrow" {
  for n in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 24, 32, 33, 128] {
    let x = bin_limbs_pattern(n + 1, 13UL)
    let other = bin_limbs_pattern(n + 2, 21UL)
    // The row also accepts even inputs. Subtracting an aligned
    // second operand cannot borrow from its zero discarded tail.
    let aligned = bin_limbs_pattern(n, 55UL)
    aligned[0] = 0UL
    let modulus = 1N << (64 * n)
    for y in [other, x, aligned] {
      let a = bin_limbs_big(x, 0, n)
      let b = bin_limbs_big(y, 0, n)
      for d in 0..<64 {
        // Also cover unshifted Y, unshifted X and a maximal shift.
        for q in [0, d, 63, (d * 53 + 7) & 63] {
          for subtract in [false, true] {
            let exact = if subtract { (a << d) - b } else { (a << d) + b }
            let expected = ((exact + (modulus << q)) >> q) % modulus
            let native = luna_window_sum(
              x,
              y,
              n,
              d,
              q,
              if subtract {
                1
              } else {
                0
              },
            )
            let portable = bin_limbs_window_sum_portable(
              x, y, n, d, q, subtract,
            )
            for result in [native, portable] {
              assert_eq(result.length(), n)
              assert_eq(bin_limbs_big(result, 0, n), expected)
            }
          }
        }
      }
      assert_eq(bin_limbs_big(x, 0, n), a)
      assert_eq(bin_limbs_big(y, 0, n), b)
    }
  }
}

///|
// oracle: A
// source: Each source limb is one. With a predecessor present, shifting
//   by 63 gives 2^63 and shifting by one gives 2. The incoming carry or
//   borrow changes only the first word. The two inputs share one array.
// shares: The entry wrappers check the array bounds. The expected words
//   are literal integer sums and differences.
test "window rows read one array through different shifts at both edges" {
  for run in [window_run_c, window_run_asm] {
    for count in [4, 5, 16, 17, 32, 33] {
      let x = FixedArray::make(count + 1, 1UL)
      let out = FixedArray::make(count, 0UL)
      for subtract in [false, true] {
        let carry = run(
          out,
          count,
          x,
          count + 1,
          -1,
          63,
          x,
          count + 1,
          -1,
          1,
          subtract,
          1UL,
        )
        assert_eq(carry, 0UL)
        for i in 0..<count {
          let delta = if i == 0 { 3UL } else { 2UL }
          let half = 1UL << 63
          assert_eq(out[i], if subtract { half - delta } else { half + delta })
        }
      }
      for value in x {
        assert_eq(value, 1UL)
      }
    }
  }
}

///|
// oracle: A
// source: With both inputs zero, a whole-word initial addend is the
//   first word. All following carries and the final carry are zero.
// shares: The two wrappers check the disjoint destination.
test "window rows preserve a full initial addend before the carry chain" {
  for run in [window_run_c, window_run_asm] {
    let x = FixedArray::make(9, 0UL)
    let out = FixedArray::make(8, 1UL)
    let carry = run(out, 8, x, 9, -1, 1, x, 9, -1, 63, false, 256UL)
    assert_eq(carry, 0UL)
    assert_eq(out[0], 256UL)
    for i in 1..<8 {
      assert_eq(out[i], 0UL)
    }
  }
}

///|
// oracle: A
// source: B = 2^64. Subtracting (B - 1)^2 from zero returns low word
// B - 1 and carry B - 1. Adding that carry to the next product gives
// B^2 - B, so the second low word is zero with carry B - 1. The
// remaining subtractions are (B - 2) - (B - 1), 1 - 1 and (B - 1) - 0.
// shares: bin_limbs_call_row selects the C, assembly and dispatch entries.
test "submul propagates a full carry through zero, borrow and cancellation" {
  let m = 0xFFFF_FFFF_FFFF_FFFFUL
  let input : FixedArray[UInt64] = [m, m, 0UL, 0UL, 0UL]
  let start : FixedArray[UInt64] = [7UL, 0UL, 0UL, m - 1UL, 1UL, m, 9UL]
  let result : FixedArray[UInt64] = [m, 0UL, m, 0UL, m]
  let carries : FixedArray[UInt64] = [0UL, m, m, 1UL, 0UL, 0UL]
  for entry in [0, 1, 2] {
    for n in 0..<=5 {
      let row = start.copy()
      let carry = bin_limbs_call_row(entry, 2, row, 1, input, 0, n, m)
      assert_eq(carry, carries[n])
      for i in 0..<row.length() {
        assert_eq(
          row[i],
          if i > 0 && i <= n {
            result[i - 1]
          } else {
            start[i]
          },
        )
      }
    }
  }
}

///|
// oracle: B
// source: compare a triangular corner with the retained terms of the
//   core BigInt product. The first row reads just one zero word. Later
//   rows must overwrite stale storage, including the final carry.
// shares: bin_limbs_pattern supplies operands. Modes 1 and 2 call the
//   native entry points even when the portable override is active.
// primitives: short_mul_retained uses core BigInt arithmetic and
//   bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first").
test "short corner with fewer rows than the drop in all row modes" {
  let a = bin_limbs_pattern(24, 33UL)
  let b = bin_limbs_pattern(24, 91UL)
  for bn in [1, 2, 3, 4, 5, 7, 8, 9, 14, 15, 16, 17] {
    let expected = short_mul_retained(a, 16, b, bn, 15)
    let width = 1 + bn
    for mode in [0, 1, 2] {
      let r = FixedArray::make(width + 1, 0xA55AUL)
      r[0] = 0UL
      bin_limbs_check_short(r, a, 16, b, bn, 15)
      if mode == 0 {
        bin_limbs_short_portable(r, a, 16, b, bn, 15)
      } else {
        luna_short(r, a, 16, b, bn, 15, mode)
      }
      bin_limbs_assert_row(r, 0, width, expected)
      assert_eq(r[width], 0xA55AUL)
    }
  }
}

///|
// oracle: S
// source: Compare the fused workspace with the recursive split, including
//   all carries and the discarded overlap. Test both orders, shared inputs,
//   equal halves, a single row on either side and the full run of word sizes.
// shares: The schoolbook, difference and join primitives are shared. The
//   recursive split has a separate output and two independent corner sums.
//   The BigInt triangle and diagonal-repair checks cover the split itself.
test "short block reuses the destination without changing either input" {
  let mask = 0xffff_ffff_ffff_ffffUL
  for k = 64; k < 128; k = k + 4 {
    for side in [2, k / 2, k - 1] {
      let width = k + side
      let n = width - 1
      let a = bin_limbs_pattern(width + 2, k.to_uint64())
      let b = bin_limbs_pattern(width + 2, side.to_uint64())
      let ones = FixedArray::make(width + 2, mask)
      for
        (x, y, an, bn) in [
          (a, b, n, k + 1),
          (b, a, k + 1, n),
          (a, a, n, n),
          (ones, ones, n, n),
        ] {
        let x0 = x.copy()
        let y0 = y.copy()
        let drop = an + bn - width
        let expected = FixedArray::make(width + 1, mask)
        let actual = expected.copy()
        bin_limbs_short_split(expected, x, an, y, bn, drop, overlap=k - side)
        let hit = bin_limbs_short_block(actual, x, an, y, bn, drop, k)
        assert_eq(hit, bin_native_short_block)
        if hit {
          assert_eq(actual, expected)
        }
        assert_eq(actual[width], mask)
        assert_eq(x, x0)
        assert_eq(y, y0)
      }
    }
  }
}

///|
// oracle: A
// source: Width 130 and k=84 require distinct output storage of at least
//   130 words, 84 high words per input and a positive overlap. Reject
//   unaligned or oversized blocks before using the workspace.
// shares: bin_limbs_pattern supplies arbitrary initial values.
test "short block rejects overlap with either input and invalid sizes" {
  let r = bin_limbs_pattern(136, 5UL)
  let a = bin_limbs_pattern(136, 7UL)
  let b = bin_limbs_pattern(136, 11UL)
  let saved = r.copy()
  assert_false(bin_limbs_short_block(r, r, 128, b, 128, 126, 84))
  assert_false(bin_limbs_short_block(r, a, 128, r, 128, 126, 84))
  let short = bin_limbs_pattern(127, 13UL)
  assert_false(bin_limbs_short_block(r, short, 128, b, 128, 126, 84))
  assert_false(bin_limbs_short_block(r, a, 128, short, 128, 126, 84))
  assert_false(bin_limbs_short_block(short, a, 128, b, 128, 126, 84))
  assert_false(bin_limbs_short_block(r, a, 128, b, 128, -1, 84))
  assert_false(bin_limbs_short_block(r, a, 128, b, 128, 126, 83))
  assert_false(bin_limbs_short_block(r, a, 128, b, 128, 126, 64))
  assert_false(bin_limbs_short_block(r, a, 128, b, 128, 126, 132))
  assert_false(bin_limbs_short_block(r, a, 128, b, 128, 119, 84))
  assert_false(bin_limbs_short_block(r, a, 128, b, 128, 128, 84))
  assert_eq(r, saved)
}

///|
// oracle: A
// source: Euclidean inequalities q*d <= high*2^64+low < (q+1)*d in core BigInt arithmetic. The high word d-1 with a maximal low word includes quotient 2^64-1, for every divisor size.
// shares: BigInt constructors and bin_limbs_pattern supply data. The inequalities use no division.
test "wide division bounds across the entire high word range" {
  let words = bin_limbs_pattern(96, 0xe14cae32722abcd1UL)
  let last = 0xffff_ffff_ffff_ffffUL
  for bits in 0..<64 {
    let top = 1UL << bits
    for d in [top, top | (words[bits] & (top - 1UL)), top + (top - 1UL)] {
      let divisor = BigInt::from_uint64(d)
      for hi in [0UL, d >> 1, d - 1UL] {
        for lo in [0UL, 1UL, words[bits + 1], last] {
          let n = (BigInt::from_uint64(hi) << 64) + BigInt::from_uint64(lo)
          for
            q in [
              binary_fast_div_wide(hi, lo, d),
              bin_div_wide_portable(hi, lo, d),
            ] {
            let floor = BigInt::from_uint64(q) * divisor
            assert_true(floor <= n && n < floor + divisor)
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: Core BigInt division gives the floor of the lower fraction
//   and the ceiling of the upper one on their respective p-bit grids.
// shares: bin_coeff_sqrt_test_value supplies the inputs. The test uses
//   bin_coeff_test_from_bigint to encode them for the kernel and
//   bin_limbs_big to decode its results. The oracle uses the original inputs.
// primitives: Core BigInt comparison, shifts, addition, subtraction,
//   division and decimal conversion are independent of the kernel.
//   Coeff::parse has level A CPython cases in coeff_radix_oracle_wbtest.mbt.
//   The level A test in coeff_test_support_wbtest.mbt checks the word
//   order of bin_limbs_big.
test "compact quotient bounds follow exact fractions on each endpoint grid" {
  for alpha in [0, 1] {
    for beta in [0, 1] {
      let mut hits = 0
      for p in [193, 248, 256, 511, 512, 575, 576, 1024] {
        let n = (p + 63) >> 6
        for (xs, ds) in [(0, 0), (1, 0), (0, 1), (23, 3), (24, 0), (0, 63)] {
          if Int32::max(xs, ds) >= p - 64 * (n - 1) {
            continue
          }
          let x = bin_coeff_sqrt_test_value(p - xs, (p * 13 + ds).to_uint64()) |
            1N
          let b = bin_coeff_sqrt_test_value(p - ds, (p * 17 + xs).to_uint64()) |
            1N
          let a = x << xs
          let den = b << ds
          let d = den - BigInt::from_int(beta)
          let next = a + BigInt::from_int(alpha)
          let lo = FixedArray::make(n, 0xa5a5UL)
          let hi = FixedArray::make(n, 0xb6b6UL)
          let shifts = bin_compact_quotient_bounds(
            lo,
            hi,
            bin_coeff_test_from_bigint(x),
            bin_coeff_test_from_bigint(b),
            p,
            alpha,
            beta,
          )
          if shifts < 0 {
            for i in 0..<n {
              assert_eq(lo[i], 0xa5a5UL)
              assert_eq(hi[i], 0xb6b6UL)
            }
            continue
          }
          hits += 1
          assert_true(xs <= 23)
          let s = if a < den { p } else { p - 1 }
          let t = if next < d { p } else { p - 1 }
          let floor = (a << s) / den
          let ceil = ((next << t) + d - 1N) / d
          assert_true(lo[n - 1] != 0UL && (lo[0] & 1UL) == 1UL)
          assert_true(hi[n - 1] != 0UL && (hi[0] & 1UL) == 1UL)
          assert_eq(bin_limbs_big(lo, 0, n) << (shifts & 63), floor << (p - s))
          assert_eq(bin_limbs_big(hi, 0, n) << (shifts >> 6), ceil << (p - t))
        }
      }
      if bin_native_short_block && bin_compact_quotient_max >= 4 {
        assert_true(hits > 0)
      }
    }
  }
}

///|
// oracle: A
// source: For the same odd b, b/b and (b-1)/(b-1) are exact. With
// A=D=b-1 and alpha=beta=1 the bounds straddle one. Neither case
// is eligible for the open-cell projection. Also test an exact 3/2
// away from a binade boundary and reject aliases.
// shares: bin_coeff_test_from_bigint and bin_limbs_big convert values.
test "compact quotient bounds decline equality and binade changes before writing" {
  let p = 512
  let n = 8
  let den = (1N << 511) + (1N << 509) + 3N
  let b = bin_coeff_test_from_bigint(den)
  let lo = FixedArray::make(n, 0xa5a5UL)
  let hi = FixedArray::make(n, 0xb6b6UL)
  for
    (x, alpha, beta) in [
      (b, 0, 0),
      (b, 1, 1),
      (bin_coeff_test_from_bigint(den - 2N), 1, 1),
      (bin_coeff_test_from_bigint((den - 1N) >> 1), 1, 1),
    ] {
    assert_eq(bin_compact_quotient_bounds(lo, hi, x, b, p, alpha, beta), -1)
  }
  let k = (1N << 510) + (1N << 507) + 1N
  let three = bin_coeff_test_from_bigint(3N * k)
  let two = bin_coeff_test_from_bigint(k)
  assert_eq(bin_compact_quotient_bounds(lo, hi, three, two, p, 0, 0), -1)
  let left = bin_coeff_test_from_bigint((3N * k - 1N) >> 1)
  let right = bin_coeff_test_from_bigint(2N * k + 1N)
  assert_eq(bin_compact_quotient_bounds(lo, hi, left, right, p, 1, 1), -1)
  let a = bin_coeff_test_from_bigint(den + (1N << 507))
  assert_eq(bin_compact_quotient_bounds(lo, lo, a, b, p, 1, 1), -1)
  assert_eq(bin_compact_quotient_bounds(b.words, hi, a, b, p, 1, 1), -1)
  assert_eq(bin_compact_quotient_bounds(lo, a.words, a, b, p, 1, 1), -1)
  assert_eq(bin_compact_quotient_bounds(lo, hi, a, b, p + 1, 1, 1), -1)
  assert_eq(bin_compact_quotient_bounds(lo, hi, a, b, p, 1, 2), -1)
  assert_eq(bin_limbs_big(a.words, 0, n), den + (1N << 507))
  assert_eq(bin_limbs_big(b.words, 0, n), den)
  for i in 0..<n {
    assert_eq(lo[i], 0xa5a5UL)
    assert_eq(hi[i], 0xb6b6UL)
  }
}
