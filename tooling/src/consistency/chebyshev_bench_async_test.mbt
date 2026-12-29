///|
using @interval {type Interval}

///|
fn endpoints(bounds : Interval) -> String {
  bounds.lower_bound().to_hex() + "|" + bounds.upper_bound().to_hex()
}

///|
fn timing_requested() -> Bool? {
  match @env.get_env_var("CHEBYSHEV_BENCH") {
    None => None
    Some("probe") => Some(false)
    Some("run") => Some(true)
    Some(_) => abort("CHEBYSHEV_BENCH must be probe or run")
  }
}

///|
/// Print the endpoints before timing. Different methods may return
/// different enclosures, so compare each result with its own reference.
async fn[Input] measure(
  id : String,
  inputs : Array[Input],
  label : (Input) -> String,
  methods : Array[(String, (Input) -> Interval)],
  timed~ : Bool,
) -> Int32 {
  for input in inputs {
    for (name, compute) in methods {
      let bounds = compute(input)
      println(
        "CHEBYSHEV_BOUNDS=\{id}|\{name}|\{label(input)}|\{endpoints(bounds)}",
      )
    }
  }
  let spec = @benchkit.immutable_bench(
    id,
    id,
    inputs,
    label,
    context => context.dataset_key.scale,
    label,
    methods.mapi(fn(index, entry) {
      let (name, compute) = entry
      @runner.Implementation::stateless(name, "1", input => {
        @model.OperationResult::completed((index, compute(input)), ())
      })
    }),
    input => methods.map(entry => (entry.1)(input)),
    (expected, actual) => expected[actual.0].identical(actual.1),
    label,
    actual => endpoints(actual.1),
  )
  if !timed {
    ignore(spec.compile().unwrap())
    return 0
  }
  let detected = @env_detect.detect(
    compiler_flags="moon --release",
    dtype_abi="interval",
    concurrency=1,
  )
  let stream = @event.streaming_jsonl(
    line => println("MAREMARK_JSONL=" + line),
    "stdout://bench/" + id,
  )
  let summary = @benchkit.run(
    spec,
    detected.snapshot,
    stream,
    20261227UL,
    @runner.ProtocolPreset::Development.validated(),
  )
  summary.failed_count
}

///|
/// CHEBYSHEV_BENCH=probe prints endpoints and compiles the plans.
/// CHEBYSHEV_BENCH=run adds timing. Neither runs in the ordinary test gate.
#skip("performance benchmark")
// oracle: S
// source: this test times both functions at fixed inputs, checking only
//   repeatability. The independent endpoint tests live in experimental/non_rh
//   and experimental/assume_rh.
// shares: the reference and the timed callbacks use the same operations.
async test "Chebyshev word bounds" {
  guard timing_requested() is Some(timed) else { return }
  let large = [
    10000000000000000000UL, 10000000000000000001UL, 15000000000000000000UL, 18446744073709551615UL,
  ]
  for precision in [53, 128] {
    let theta = [598UL, 599UL, 1422UL, 1423UL]
    theta.append(large)
    let psi = [73UL, 74UL, 129UL, 130UL]
    psi.append(large)
    let theta_failures = measure(
      "chebyshev/theta/p\{precision}",
      theta,
      n => n.to_string(),
      [
        ("non_rh", n => @non_rh.chebyshev_theta(n, precision~).unwrap()),
        ("assume_rh", n => @assume_rh.chebyshev_theta(n, precision~).unwrap()),
      ],
      timed~,
    )
    assert_eq(theta_failures, 0)
    let psi_failures = measure(
      "chebyshev/psi/p\{precision}",
      psi,
      n => n.to_string(),
      [
        ("non_rh", n => @non_rh.chebyshev_psi(n, precision~).unwrap()),
        ("assume_rh", n => @assume_rh.chebyshev_psi(n, precision~).unwrap()),
      ],
      timed~,
    )
    assert_eq(psi_failures, 0)
  }
}

///|
/// Both functions share the wide algorithm. Hold the precision fixed first,
/// then let it grow with the argument. Parsing happens before the timer.
#skip("performance benchmark")
// oracle: S
// source: timing and repeatability only. Independent decimal references
//   and rounding witnesses are in experimental/assume_rh.
// shares: the reference and the timed callback use the same operation.
async test "Chebyshev wide bounds" {
  guard timing_requested() is Some(timed) else { return }
  let inputs = [128, 512, 2048, 8192].map(bits => {
    @binary.BinCoeff::parse("d9".repeat(bits / 8), radix=16).unwrap()
  })
  let failures = measure(
    "chebyshev/psi/coeff",
    inputs,
    n => n.bit_length().to_string(),
    [
      ("assume_rh/p53", n => @assume_rh.chebyshev_psi_coeff(n).unwrap()),
      (
        "assume_rh/full",
        n => {
          @assume_rh.chebyshev_psi_coeff(n, precision=n.bit_length()).unwrap()
        },
      ),
    ],
    timed~,
  )
  assert_eq(failures, 0)
}
