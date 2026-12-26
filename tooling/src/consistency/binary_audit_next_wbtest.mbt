///|
// oracle: A
// source: IEEE 754-2019 5.3.1 gives the outward infinity and inward finite endpoint. The mixed-precision extension in the binary API manual assigns the context precision to every result. At p=3 and e_max=2 the endpoint magnitude is (2^3-1) * 2^0 = 7.
// shares: Binary::inf builds the operands, to_string and precision read the result, BinaryFlags::new checks that no flag was raised
test "binary neighbors of infinity carry the destination precision" {
  let context = @binary.BinaryContext::new(precision=3, e_max=2)
  for negative in [false, true] {
    let x = @binary.Binary::inf(negative~, precision=113)
    let (up, up_flags) = x.next_up_ctx(context)
    let (down, down_flags) = x.next_down_ctx(context)
    assert_eq(up.to_string(), if negative { "-7p0" } else { "inf" })
    assert_eq(down.to_string(), if negative { "-inf" } else { "7p0" })
    assert_eq(up.precision(), 3)
    assert_eq(down.precision(), 3)
    assert_true(up_flags == @binary.BinaryFlags::new())
    assert_true(down_flags == @binary.BinaryFlags::new())
  }
}
