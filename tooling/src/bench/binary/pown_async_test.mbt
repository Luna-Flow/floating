///|
#skip("performance benchmark")
// oracle: S
// source: the reference of the benchmark is the library function that the implementation times: the block shows that
//   the timed run completes and agrees with itself, it makes no claim of correctness; the correctness oracles of
//   pown are the class tests in library/src/binary/pown_route_classes_wbtest.mbt
// shares: Binary::pown_ctx is both the reference and the timed implementation
async test "binary pown core path" {
  for pair in pown_bases() {
    let name = pair.0
    let stream = @event.streaming_jsonl(
      line => println("MAREMARK_JSONL=" + line),
      "stdout://bench/binary/pown/" + name,
    )
    let summary = @benchkit.run(
      pown_spec(name, pair.1),
      @benchkit.environment(
        @model.ExecutionTarget::Native,
        "binary-pown",
        "binary-pown-" + name,
      ),
      stream,
      20260715UL,
      @runner.ProtocolPreset::Development.validated(),
    )
    assert_eq(summary.failed_count, 0)
  }
}
