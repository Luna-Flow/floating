///|
/// `acc = sum_{i < N} c_i r^i` evaluated on integers, `N = blocks * block`
/// (`coefficients.length() >= N`): `P_beta = sum_(j < m) c_(beta m + j) p_j`,
/// `Acc_(b-1) = P_(b-1)` and `Acc_beta = P_beta + floor(p_m Acc_(beta+1) / 2^f)`.
/// Then `acc <= 2^f sum c_i r^i`, and the deficit is
/// `eps_beta < 2 sum_j c_(beta m + j) + 2 Acc_(beta+1) / 2^f + 1 +
/// r^m eps_(beta+1)` in the units of the common denominator `D` of the
/// coefficients: the powers are short by less than 2 each, the product by
/// `p_m` is short by less than `2 Acc_(beta+1) / 2^f`, one floor loses 1, and
/// the previous deficit is multiplied by `r^m < 2^-(k m)`. A kernel states the
/// resulting constant for its coefficients (`exp` with `c_i = N! / i!`:
/// `eps < 8` in units of `N!`, from `1.44 + 3.4 + 1 + eps / 16`, see
/// `binary_exp_taylor_fixed`).
fn rect_sum(
  coefficients : Array[Coeff],
  powers : Array[Coeff],
  plan : RectPlan,
  f : Int32,
) -> Coeff {
  let m = plan.block
  let mut acc = Coeff::zero()
  let mut beta = plan.blocks - 1
  while beta >= 0 {
    let base = (beta * m).to_int()
    let mut block = coefficients[base].mul(powers[0])
    for j in 1..<m.to_int() {
      block = block.add(coefficients[base + j].mul(powers[j]))
    }
    if beta == plan.blocks - 1 {
      acc = block
    } else {
      acc = block.add(powers[m.to_int()].mul(acc).shift_right(f))
    }
    beta -= 1
  }
  acc
}

///|
#inline
fn binary_exp_taylor_low(a : Coeff, f : Int32, plan : RectPlan) -> Coeff {
  binary_exp_taylor_coeff(a, f, plan)
}
