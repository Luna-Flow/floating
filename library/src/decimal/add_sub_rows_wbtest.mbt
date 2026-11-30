///|
// oracle-file: A
// producer: tools/generate_decimal_add_sub_rows.py (CPython `decimal`, libmpdec)
// input: inputs picked from a seeded grid for the route they take (plain word route, small addend, certain overflow, sticky absorption, exact sum, two zeros, one zero), contexts of precision 1 to 16 in all eight rounding directions, three exponent ranges, clamp on and off
// library-ran: no
// shares: nothing in the table; the test parses the operands with Decimal::from_string_ctx and compares to_string text and three flags
// check: python3 tools/generate_decimal_add_sub_rows.py --check

///|
fn add_sub_route_rows() -> Array[
  (
    String,
    String,
    Int32,
    Int32,
    Int32,
    String,
    Bool,
    String,
    String,
    String,
    String,
  ),
] {
  [
    (
      "R1", "add", 1, -30, 40, "half_even", false, "550E-2", "76E-1", "1E+1", "x..",
    ),
    (
      "R1", "sub", 1, -30, 40, "half_even", false, "550E-2", "76E-1", "-2", "x..",
    ),
    (
      "R1", "add", 1, -30, 40, "half_up", false, "-50E-29", "-2E-28", "-7E-28", "...",
    ),
    (
      "R1", "sub", 1, -30, 40, "half_up", false, "-50E-29", "-2E-28", "-3E-28", "...",
    ),
    (
      "R1", "add", 1, -30, 40, "half_down", false, "1E-30", "81E-31", "9E-30", "x..",
    ),
    (
      "R1", "sub", 1, -30, 40, "half_down", false, "1E-30", "81E-31", "-7E-30", "x..",
    ),
    ("R1", "add", 1, -30, 40, "down", false, "-87E4", "-100E3", "-9E+5", "x.."),
    ("R1", "sub", 1, -30, 40, "down", false, "-87E4", "-100E3", "-7E+5", "x.."),
    ("R1", "add", 1, -30, 40, "ceiling", false, "2E39", "1E39", "3E+39", "..."),
    ("R1", "sub", 1, -30, 40, "ceiling", false, "2E39", "1E39", "1E+39", "..."),
    ("R3", "sub", 1, -30, 40, "half_even", false, "1E0", "-999E-4", "1", "x.."),
    (
      "R3", "add", 1, -30, 40, "half_even", false, "9E5", "-1E-99995", "9E+5", "x..",
    ),
    (
      "R3", "sub", 1, -30, 40, "half_up", false, "1E-28", "-99E-30", "2E-28", "x..",
    ),
    (
      "R3", "add", 1, -30, 40, "half_up", false, "-9E5", "-9999E-99998", "-9E+5",
      "x..",
    ),
    (
      "R3", "add", 1, -30, 40, "half_down", false, "3E-30", "505E-33", "4E-30", "x..",
    ),
    (
      "R3", "sub", 1, -30, 40, "half_down", false, "3E-30", "505E-33", "2E-30", "x..",
    ),
    ("R3", "add", 1, -30, 40, "down", false, "8E-30", "163E-34", "8E-30", "x.."),
    ("R3", "sub", 1, -30, 40, "down", false, "8E-30", "163E-34", "7E-30", "x.."),
    ("R3", "add", 1, -30, 40, "ceiling", false, "-2E0", "-402E-62", "-2", "x.."),
    ("R3", "sub", 1, -30, 40, "ceiling", false, "-2E0", "-402E-62", "-1", "x.."),
    (
      "R3o", "add", 1, -30, 40, "half_even", false, "-47E38", "-191E39", "-inf",
      "x.o",
    ),
    (
      "R3o", "sub", 1, -30, 40, "half_even", true, "9E40", "-5550E39", "inf", "x.o",
    ),
    (
      "R3o", "add", 1, -30, 40, "half_up", true, "9999E36", "505E39", "inf", "x.o",
    ),
    (
      "R3o", "sub", 1, -95, 96, "half_up", true, "-9999E93", "64E87", "-inf", "x.o",
    ),
    (
      "R3o", "sub", 1, -30, 40, "half_down", false, "150E37", "-3E41", "inf", "x.o",
    ),
    (
      "R3o", "add", 1, -95, 96, "half_down", false, "7E95", "9999E94", "inf", "x.o",
    ),
    ("R3o", "add", 1, -30, 40, "down", false, "-1E39", "-2E41", "-9E+40", "x.o"),
    ("R3o", "sub", 1, -30, 40, "down", true, "100E37", "-5E41", "9E+40", "x.o"),
    (
      "R3o", "add", 1, -30, 40, "ceiling", false, "-6586E37", "-10E41", "-9E+40",
      "x.o",
    ),
    ("R3o", "sub", 1, -30, 40, "ceiling", true, "99E38", "-1E41", "inf", "x.o"),
    (
      "R4", "add", 1, -30, 40, "half_even", false, "55E39", "15E31", "6E+40", "x..",
    ),
    (
      "R4", "sub", 1, -30, 40, "half_even", false, "55E39", "15E31", "5E+40", "x..",
    ),
    (
      "R4", "add", 1, -30, 40, "half_even", true, "-1E-30", "8842E-3000033", "-1E-30",
      "xu.",
    ),
    (
      "R4", "add", 1, -30, 40, "half_up", false, "55E38", "-184E34", "5E+39", "x..",
    ),
    (
      "R4", "sub", 1, -30, 40, "half_up", false, "55E38", "-184E34", "6E+39", "x..",
    ),
    (
      "R4", "sub", 1, -30, 40, "half_up", false, "-1000E-33", "-17E-35", "-1E-30",
      "xu.",
    ),
    (
      "R4", "add", 1, -30, 40, "half_up", true, "-1E-30", "1E-34", "-1E-30", "xu.",
    ),
    (
      "R4", "add", 1, -30, 40, "half_down", false, "-926E35", "1E29", "-9E+37", "x..",
    ),
    (
      "R4", "sub", 1, -30, 40, "half_down", false, "-926E35", "1E29", "-9E+37", "x..",
    ),
    (
      "R4", "sub", 1, -30, 40, "half_down", false, "-1E-30", "-4E-100030", "-1E-30",
      "xu.",
    ),
    (
      "R4", "add", 1, -95, 96, "half_down", false, "1000E-98", "-9E-100095", "1E-95",
      "xu.",
    ),
    (
      "R4", "sub", 1, -30, 40, "down", false, "-1000E-33", "-1000E-100033", "-0E-30",
      "xu.",
    ),
    (
      "R4", "add", 1, -95, 96, "down", false, "-10E-96", "9E-99", "-0E-95", "xu.",
    ),
    ("R4", "sub", 1, -30, 40, "ceiling", true, "1E-30", "5E-34", "1E-30", "xu."),
    (
      "R4", "sub", 1, -30, 40, "floor", false, "1E-30", "88E-1031", "0E-30", "xu.",
    ),
    (
      "R4", "add", 1, -95, 96, "floor", true, "-1E-95", "511E-100097", "-1E-95",
      "xu.",
    ),
    (
      "R4", "add", 1, -30, 40, "up", true, "10E-31", "-10E-100031", "1E-30", "xu.",
    ),
    (
      "R4", "sub", 1, -95, 96, "up", false, "1E-95", "372E-3000097", "1E-95", "xu.",
    ),
    (
      "R4", "add", 1, -30, 40, "zero_five_up", true, "-100E-32", "60E-34", "-1E-30",
      "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "half_even", false, "1E-30", "-999E-92", "1.0E-30",
      "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "half_even", false, "-166E-33", "50005E-3000035",
      "-2E-31", "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "half_up", false, "-10E-32", "-100E-38", "-1E-31",
      "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "half_up", false, "-10E-32", "-100E-38", "-1E-31",
      "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "half_down", false, "1E-30", "1E-35", "1.0E-30", "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "half_down", false, "-39174E-35", "-539E-100033",
      "-4E-31", "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "down", false, "10E-31", "10E-3000031", "9E-31", "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "down", false, "-55E-32", "-67E-100032", "-5E-31",
      "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "ceiling", false, "-1E-30", "-9E-36", "-9E-31", "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "ceiling", false, "-10E-32", "1E-3000031", "-0E-31",
      "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "floor", false, "-1E-31", "1E-1031", "-1E-31", "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "floor", false, "-1E-31", "1E-1031", "-2E-31", "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "up", false, "999E-33", "555E-37", "1.0E-30", "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "up", false, "999E-33", "555E-37", "1.0E-30", "xu.",
    ),
    (
      "R4", "add", 2, -30, 40, "zero_five_up", false, "374E-33", "-36E-36", "3E-31",
      "xu.",
    ),
    (
      "R4", "sub", 2, -30, 40, "zero_five_up", false, "374E-33", "-36E-36", "3E-31",
      "xu.",
    ),
    (
      "R4", "add", 3, -30, 40, "half_even", false, "-888E-34", "99E-47", "-9E-32",
      "xu.",
    ),
    (
      "R4", "sub", 3, -30, 40, "half_even", false, "-888E-34", "99E-47", "-9E-32",
      "xu.",
    ),
    (
      "R4", "add", 3, -30, 40, "half_up", false, "-468E-34", "6280E-43", "-5E-32",
      "xu.",
    ),
    (
      "R4", "sub", 3, -30, 40, "half_up", false, "-468E-34", "6280E-43", "-5E-32",
      "xu.",
    ),
    (
      "R4", "add", 3, -30, 40, "half_down", false, "150E-34", "-870E-3000034", "1E-32",
      "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "half_even", false, "1E0", "-999E-4", "0.9", "x..",
    ),
    (
      "R5", "sub", 1, -30, 40, "half_even", false, "-37E-31", "100E-31", "-1E-29",
      "x..",
    ),
    (
      "R5", "add", 1, -30, 40, "half_even", false, "10E-31", "-759E-34", "1E-30",
      "xu.",
    ),
    (
      "R5", "sub", 1, -95, 96, "half_even", false, "1E-95", "5550E-99", "0E-95",
      "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "half_up", false, "5050E34", "-757E33", "5E+37", "x..",
    ),
    (
      "R5", "sub", 1, -30, 40, "half_up", false, "5050E34", "-757E33", "5E+37", "x..",
    ),
    (
      "R5", "add", 1, -30, 40, "half_up", true, "100E-32", "-6583E-35", "1E-30",
      "xu.",
    ),
    (
      "R5", "sub", 1, -95, 96, "half_up", false, "55E-96", "5E-95", "1E-95", "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "half_down", false, "-3407E2", "-3E3", "-3E+5", "x..",
    ),
    (
      "R5", "sub", 1, -30, 40, "half_down", false, "-3407E2", "-3E3", "-3E+5", "x..",
    ),
    (
      "R5", "sub", 1, -30, 40, "half_down", false, "10E-31", "1E-32", "1E-30", "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "half_down", true, "-1505E-33", "1000E-33", "-1E-30",
      "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "down", false, "1000E-33", "-6827E-35", "0E-30", "xu.",
    ),
    (
      "R5", "sub", 1, -30, 40, "down", true, "-9177E-33", "-99E-31", "0E-30", "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "ceiling", false, "1101E-33", "-1791E-34", "1E-30",
      "xu.",
    ),
    ("R5", "sub", 1, -95, 96, "ceiling", true, "1E-95", "4E-96", "1E-95", "xu."),
    (
      "R5", "sub", 1, -30, 40, "floor", false, "1E-30", "1000E-35", "0E-30", "xu.",
    ),
    ("R5", "add", 1, -30, 40, "up", true, "1005E-33", "-4E-32", "1E-30", "xu."),
    (
      "R5", "sub", 1, -95, 96, "up", true, "550E-97", "6367E-98", "-1E-95", "xu.",
    ),
    (
      "R5", "sub", 1, -30, 40, "zero_five_up", false, "-9999E-31", "-1E-27", "1E-30",
      "xu.",
    ),
    (
      "R5", "add", 1, -30, 40, "zero_five_up", true, "10E-31", "-9733E-35", "1E-30",
      "xu.",
    ),
    (
      "R5", "add", 2, -30, 40, "half_even", true, "3E-31", "-9E-32", "2E-31", "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "half_even", true, "3E-31", "-9E-32", "4E-31", "xu.",
    ),
    (
      "R5", "add", 2, -30, 40, "half_up", false, "-10E-31", "1E-32", "-1.0E-30",
      "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "half_up", false, "-100E-32", "-16E-33", "-1.0E-30",
      "xu.",
    ),
    (
      "R5", "add", 2, -30, 40, "half_down", false, "-10E-31", "2054E-34", "-8E-31",
      "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "half_down", true, "50500E-35", "-3455E-38", "5E-31",
      "xu.",
    ),
    (
      "R5", "add", 2, -30, 40, "down", false, "-577E-33", "-22546E-37", "-5E-31",
      "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "down", false, "-577E-33", "-22546E-37", "-5E-31",
      "xu.",
    ),
    (
      "R5", "add", 2, -30, 40, "ceiling", false, "-20109E-35", "39E-35", "-2E-31",
      "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "ceiling", false, "-20109E-35", "39E-35", "-2E-31",
      "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "floor", false, "10000E-34", "555E-34", "9E-31", "xu.",
    ),
    ("R5", "add", 2, -30, 40, "floor", true, "17E-32", "65E-33", "2E-31", "xu."),
    (
      "R5", "add", 2, -30, 40, "up", false, "-100E-33", "10050E-36", "-1E-31", "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "up", false, "-100E-33", "10050E-36", "-2E-31", "xu.",
    ),
    (
      "R5", "sub", 2, -30, 40, "zero_five_up", false, "-99999E-35", "-1E-32", "-9E-31",
      "xu.",
    ),
    (
      "R5", "add", 2, -30, 40, "zero_five_up", false, "-79073E-35", "1050E-34", "-6E-31",
      "xu.",
    ),
    (
      "R5", "add", 3, -30, 40, "half_even", false, "-10E-33", "5005E-34", "4.9E-31",
      "xu.",
    ),
    (
      "R5", "sub", 3, -30, 40, "half_even", false, "-10E-33", "5005E-34", "-5.1E-31",
      "xu.",
    ),
    (
      "R5", "add", 3, -30, 40, "half_up", false, "-86E-33", "-369E-38", "-9E-32",
      "xu.",
    ),
    ("Z1", "add", 1, -30, 40, "half_even", true, "0E0", "0E-8", "0E-8", "..."),
    ("Z1", "sub", 1, -30, 40, "half_even", true, "0E0", "0E-8", "0E-8", "..."),
    (
      "Z1", "add", 1, -30, 40, "half_up", false, "-0E37", "0E-963", "0E-30", "...",
    ),
    (
      "Z1", "sub", 1, -30, 40, "half_up", false, "-0E37", "0E-963", "-0E-30", "...",
    ),
    (
      "Z1", "add", 1, -95, 96, "half_down", false, "-0E93", "-0E33", "-0E+33", "...",
    ),
    (
      "Z1", "sub", 1, -95, 96, "half_down", false, "-0E93", "-0E33", "0E+33", "...",
    ),
    ("Z1", "add", 1, -95, 96, "ceiling", true, "0E95", "-0E95", "0E+95", "..."),
    ("Z1", "sub", 1, -95, 96, "ceiling", true, "0E95", "-0E95", "0E+95", "..."),
    (
      "Z1", "add", 1, -30, 40, "floor", true, "-0E0", "-0E-100000", "-0E-30", "...",
    ),
    (
      "Z1", "sub", 1, -30, 40, "floor", true, "-0E0", "-0E-100000", "-0E-30", "...",
    ),
    (
      "Z2p", "add", 1, -30, 40, "half_even", false, "9999E2", "-0E3", "1E+6", "x..",
    ),
    (
      "Z2p", "sub", 1, -30, 40, "half_even", false, "9999E2", "-0E3", "1E+6", "x..",
    ),
    (
      "Z2p", "add", 1, -30, 40, "half_up", false, "-0E39", "-1E-2999961", "-0E-30",
      "xu.",
    ),
    (
      "Z2p", "sub", 1, -30, 40, "half_up", false, "-0E39", "-1E-2999961", "0E-30",
      "xu.",
    ),
    (
      "Z2p", "add", 1, -30, 40, "half_down", false, "0E37", "1E35", "1E+35", "...",
    ),
    (
      "Z2p", "sub", 1, -30, 40, "half_down", false, "0E37", "1E35", "-1E+35", "...",
    ),
    (
      "Z2p", "add", 1, -30, 40, "down", false, "0E39", "-100E34", "-1E+36", "...",
    ),
    ("Z2p", "sub", 1, -30, 40, "down", false, "0E39", "-100E34", "1E+36", "..."),
    (
      "Z2p", "add", 1, -30, 40, "ceiling", false, "-0E-30", "4418E-34", "1E-30",
      "xu.",
    ),
    (
      "Z2p", "sub", 1, -30, 40, "ceiling", false, "-0E-30", "4418E-34", "-0E-30",
      "xu.",
    ),
    ("Z2p", "add", 1, -30, 40, "floor", false, "150E35", "0E37", "1E+37", "x.."),
    ("Z2p", "sub", 1, -30, 40, "floor", false, "150E35", "0E37", "1E+37", "x.."),
    (
      "Z2p", "add", 1, -30, 40, "up", false, "-1099E2", "-0E-99995", "-2E+5", "x..",
    ),
    (
      "Z2p", "sub", 1, -30, 40, "up", false, "-1099E2", "-0E-99995", "-2E+5", "x..",
    ),
    (
      "Z2p", "add", 1, -30, 40, "zero_five_up", false, "1679E37", "-0E-99960", "1E+40",
      "x..",
    ),
    (
      "Z2p", "sub", 1, -30, 40, "zero_five_up", false, "1679E37", "-0E-99960", "1E+40",
      "x..",
    ),
    (
      "Z2p", "add", 2, -30, 40, "half_even", false, "-0E37", "10000E-99967", "0E-31",
      "xu.",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "half_even", false, "-0E37", "10000E-99967", "-0E-31",
      "xu.",
    ),
    (
      "Z2p", "add", 2, -30, 40, "half_even", false, "-0E40", "105E37", "1.0E+39",
      "x..",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "half_even", false, "-0E40", "105E37", "-1.0E+39",
      "x..",
    ),
    (
      "Z2p", "add", 2, -30, 40, "half_up", false, "-0E39", "-75E33", "-7.5E+34",
      "...",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "half_up", false, "-0E39", "-75E33", "7.5E+34", "...",
    ),
    ("Z2p", "add", 2, -30, 40, "half_up", false, "-0E5", "2E5", "2E+5", "..."),
    ("Z2p", "sub", 2, -30, 40, "half_up", false, "-0E5", "2E5", "-2E+5", "..."),
    (
      "Z2p", "add", 2, -30, 40, "half_down", false, "-42E-29", "0E-32", "-4.2E-28",
      "...",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "half_down", false, "-42E-29", "0E-32", "-4.2E-28",
      "...",
    ),
    (
      "Z2p", "add", 2, -30, 40, "down", false, "-0E-30", "-3933E-32", "-3.9E-29",
      "x..",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "down", false, "-0E-30", "-3933E-32", "3.9E-29",
      "x..",
    ),
    (
      "Z2p", "add", 2, -30, 40, "ceiling", false, "0E40", "-4693E37", "-4.6E+40",
      "x..",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "ceiling", false, "0E40", "-4693E37", "4.7E+40",
      "x..",
    ),
    (
      "Z2p", "add", 2, -30, 40, "floor", false, "-73608E-4", "-0E-4", "-7.4", "x..",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "floor", false, "-73608E-4", "-0E-4", "-7.4", "x..",
    ),
    (
      "Z2p", "add", 2, -30, 40, "up", false, "-99E38", "-0E37", "-9.9E+39", "...",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "up", false, "-99E38", "-0E37", "-9.9E+39", "...",
    ),
    (
      "Z2p", "add", 2, -30, 40, "zero_five_up", false, "0E39", "-93E36", "-9.3E+37",
      "...",
    ),
    (
      "Z2p", "sub", 2, -30, 40, "zero_five_up", false, "0E39", "-93E36", "9.3E+37",
      "...",
    ),
    (
      "Z2p", "add", 3, -30, 40, "half_even", false, "-862E-30", "0E-30", "-8.62E-28",
      "...",
    ),
    (
      "Z2p", "sub", 3, -30, 40, "half_even", false, "-862E-30", "0E-30", "-8.62E-28",
      "...",
    ),
    (
      "Z2p", "add", 3, -30, 40, "half_up", false, "-0E-30", "-100055E-35", "-1.00E-30",
      "x..",
    ),
    (
      "Z2p", "sub", 3, -30, 40, "half_up", false, "-0E-30", "-100055E-35", "1.00E-30",
      "x..",
    ),
    ("Z2p", "add", 2, -30, 40, "half_even", false, "2E0", "-0E-5", "2.0", "..."),
    ("Z2p", "sub", 2, -30, 40, "half_even", false, "2E0", "-0E-5", "2.0", "..."),
    (
      "Z2p", "add", 3, -30, 40, "half_even", false, "15E0", "0E-3", "15.0", "...",
    ),
    (
      "Z2p", "sub", 3, -30, 40, "half_even", false, "15E0", "0E-3", "15.0", "...",
    ),
    (
      "Z2p", "add", 5, -30, 40, "half_even", false, "7E0", "0E-9", "7.0000", "...",
    ),
    (
      "Z2p", "sub", 5, -30, 40, "half_even", false, "7E0", "0E-9", "7.0000", "...",
    ),
    (
      "Z2p", "add", 5, -30, 40, "half_even", false, "123E0", "0E-9", "123.00", "...",
    ),
    (
      "Z2p", "sub", 5, -30, 40, "half_even", false, "123E0", "0E-9", "123.00", "...",
    ),
    (
      "Z2p", "add", 4, -30, 40, "half_even", false, "-9E+2", "0E-30", "-900.0", "...",
    ),
    (
      "Z2p", "sub", 4, -30, 40, "half_even", false, "-9E+2", "0E-30", "-900.0", "...",
    ),
    ("Z2p", "add", 1, -30, 40, "half_even", false, "4E0", "0E-4", "4", "..."),
    ("Z2p", "sub", 1, -30, 40, "half_even", false, "4E0", "0E-4", "4", "..."),
  ]
}
