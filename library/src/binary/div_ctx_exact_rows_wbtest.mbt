// IEEE Std 754-2019 5.4.1 (division) with 4.3.1 and 4.3.2 (re-read from the extracted PDF text in ~/Zotero/storage, 2026-12-01): the quotient is the infinitely precise result rounded once in the direction of the context, nearest ties to even or toward positive, negative or zero; the result carries the inexact flag exactly when it differs from the infinitely precise quotient.
// The rows below divide `N * 2^-7` by `D * 2^3` in a context of the stated precision (default exponent range): quotients of 64 and 65 bits, divisors 3, 2^64 + 1 and an odd 130-bit number, the dividend an exact multiple and that multiple plus or minus 1 (gap 63 to 65: the route of the exact division at scale 0), and two rows of a 40-bit quotient (the low-word test).

///|
// oracle: A
// source: hand-derived rows (N, D, p, mode, expected odd coefficient and exponent, inexact) computed with CPython `fractions.Fraction` by the script quoted at the end of this file (exact rational quotient, floor of the scaled value, the rounding rule of IEEE 754-2019 4.3.1 and 4.3.2 applied by hand), library-ran: no
// shares: BinCoeff::parse and Binary::make build the operands and the expected values
test "div_ctx of exact quotients and their neighbours: hand-derived rows at quotient widths 40, 64 and 65" {
  let rows : Array[
    (String, String, String, Int32, BinaryRoundingMode, String, Int32, Bool),
  ] = [
    (
      "q64*3 exact, p=64 nearest even",
      "45551347594355745255",
      "3",
      64,
      RoundTiesToEven,
      "15183782531451915085",
      -10,
      false,
    ),
    (
      "q65*(2^64+1) exact tie, p=64 nearest even",
      "557974098678084487441215661867998736267",
      "18446744073709551617",
      64,
      RoundTiesToEven,
      "7561959124717755363",
      -8,
      true,
    ),
    (
      "q65*(2^64+1) exact tie, p=64 toward negative",
      "557974098678084487441215661867998736267",
      "18446744073709551617",
      64,
      RoundTowardNegative,
      "15123918249435510725",
      -9,
      true,
    ),
    (
      "q64*d130+1, p=70 toward positive",
      "15215541655993621638196769033747097551921508727156038033796",
      "1002091647748241930219385873477210150927",
      70,
      RoundTowardPositive,
      "971762082012922565441",
      -16,
      true,
    ),
    (
      "q64*d130-1, p=70 toward negative",
      "15215541655993621638196769033747097551921508727156038033794",
      "1002091647748241930219385873477210150927",
      70,
      RoundTowardNegative,
      "971762082012922565439",
      -16,
      true,
    ),
    (
      "q65*3+1, p=64 nearest even",
      "90743509496613064354",
      "3",
      64,
      RoundTiesToEven,
      "7561959124717755363",
      -8,
      true,
    ),
    (
      "q65*3-1, p=64 toward zero",
      "90743509496613064352",
      "3",
      64,
      RoundTowardZero,
      "15123918249435510725",
      -9,
      true,
    ),
    (
      "q64*(2^64+1) exact, p=128 nearest even",
      "280091350428555228126091100911308442445",
      "18446744073709551617",
      128,
      RoundTiesToEven,
      "15183782531451915085",
      -10,
      false,
    ),
    (
      "q40*d130 exact, p=100 nearest even",
      "781768769160862906194440034909247290648242671609209",
      "1002091647748241930219385873477210150927",
      100,
      RoundTiesToEven,
      "780136997367",
      -10,
      false,
    ),
    (
      "q40*3+1, p=100 toward positive",
      "2340410992102",
      "3",
      100,
      RoundTowardPositive,
      "449718360402106882427043097259",
      -69,
      true,
    ),
  ]
  for row in rows {
    let (label, n_text, d_text, p, mode, c_text, e, inexact) = row
    let n = BinCoeff::parse(n_text).unwrap()
    let d = BinCoeff::parse(d_text).unwrap()
    let left = Binary::make(n, -7, n.bit_length())
    let right = Binary::make(d, 3, d.bit_length())
    let expected = Binary::make(BinCoeff::parse(c_text).unwrap(), e, p)
    let (value, flags) = left.div_ctx(
      right,
      BinaryContext::new(precision=p, rounding=mode),
    )
    assert_true(
      value.identical(expected),
      msg="\{label}: \{value.to_hex()} against \{expected.to_hex()}",
    )
    assert_eq(flags.inexact(), inexact, msg=label)
  }
}

// The generator of the rows above (CPython 3, `python3 rows.py` prints the label, the gap, the odd coefficient, the exponent and the inexact flag of each row):
// from fractions import Fraction
// import math
// def rnd(x, p, mode):
//     # x nonzero Fraction, round to p significant bits; returns (coeff odd, exp, inexact)
//     neg = x < 0; a = -x if neg else x
//     e = a.numerator.bit_length() - a.denominator.bit_length()
//     if Fraction(2)**e > a: e -= 1
//     if Fraction(2)**(e+1) <= a: e += 1   # 2^e <= a < 2^(e+1)
//     ulp = Fraction(2)**(e - p + 1)
//     q = a / ulp; fl = math.floor(q); rem = q - fl
//     if rem == 0: c, inex = fl, False
//     else:
//         inex = True
//         if mode == 'RNE': up = rem > Fraction(1,2) or (rem == Fraction(1,2) and fl % 2 == 1)
//         elif mode == 'RTZ': up = False
//         elif mode == 'RTP': up = not neg
//         elif mode == 'RTN': up = neg
//         c = fl + (1 if up else 0)
//     ex = e - p + 1
//     while c % 2 == 0: c //= 2; ex += 1
//     return (-c if neg else c), ex, inex
// q64 = 0xD2B7A1C3E5F90B4D
// q65 = 0x1A3C5E7092B4D6F8B
// d3, d65 = 3, 2**64 + 1
// d130 = (1 << 129) | 0x2F1E3D4C5B6A79881726354453627180F | 1
// assert q64.bit_length()==64 and q65.bit_length()==65 and d130.bit_length()==130 and d130%2==1
// q40 = 0xB5A3C9E1F7
// assert q40.bit_length()==40
// EN, ED = -7, 3
// rows = [
//  ("q64*3 exact, p=64 nearest even", q64*d3, d3, 64, 'RNE'),
//  ("q65*(2^64+1) exact tie, p=64 nearest even", q65*d65, d65, 64, 'RNE'),
//  ("q65*(2^64+1) exact tie, p=64 toward negative", q65*d65, d65, 64, 'RTN'),
//  ("q64*d130+1, p=70 toward positive", q64*d130+1, d130, 70, 'RTP'),
//  ("q64*d130-1, p=70 toward negative", q64*d130-1, d130, 70, 'RTN'),
//  ("q65*3+1, p=64 nearest even", q65*d3+1, d3, 64, 'RNE'),
//  ("q65*3-1, p=64 toward zero", q65*d3-1, d3, 64, 'RTZ'),
//  ("q64*(2^64+1) exact, p=128 nearest even", q64*d65, d65, 128, 'RNE'),
//  ("q40*d130 exact, p=100 nearest even", q40*d130, d130, 100, 'RNE'),
//  ("q40*3+1, p=100 toward positive", q40*d3+1, d3, 100, 'RTP'),
// ]
// out=[]
// for lab,n,d,p,m in rows:
//     x = Fraction(n,d) * Fraction(2)**(EN-ED)
//     c,e,inex = rnd(x,p,m)
//     out.append((lab,n,d,p,m,c,e,inex))
//     print(lab, n.bit_length()-d.bit_length(), c, e, inex)
// import json; json.dump(out, open('rows.json','w'))
