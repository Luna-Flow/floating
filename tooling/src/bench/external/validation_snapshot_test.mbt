///|
/// Replay only the dataset validation hooks used by mare_mark 0.4.2.
/// As in the runner, collect both outputs before looking at the first.
fn[Input, Item] check_validation_buffers(
  spec : @runner.BenchSpec[
    Int32,
    Input,
    Input,
    Array[String],
    Array[Item],
    Unit,
    Array[Item]?,
    Array[Item]?,
  ],
  slots : (Input) -> Array[Item],
) -> Unit raise {
  let plan = spec.compile().unwrap().case
  let fixture = plan.fixture
  let generation = @model.GenerationContext::new(
    1UL,
    "default",
    plan.id,
    @model.DatasetKey::new(plan.scales[0], 0),
    fixture.id,
    fixture.version,
  )
  let input = (fixture.materialize)(generation)
  let prepare = (id : String, sample : Int32) => {
    (fixture.prepare)(
      (fixture.clone_input)(input),
      id,
      @fixture.SampleContext::new(sample, id, sample),
    )
  }
  let actual : Array[@model.ExecutionOutcome[Array[Item]]] = []
  assert_eq(plan.implementations.map(item => item.id), ["floating", "null"])
  for item in plan.implementations {
    let prepared = prepare(item.id, -1)
    guard item.execution is InProcess(run) else { abort("expected in-process") }
    let result = run(prepared, (item.initial_context)())
    actual.push(result.outcome)
    (fixture.reset)(prepared, @fixture.ResetContext::new(-1, item.id))
  }
  guard plan.oracle is Reference(oracle) else { abort("expected reference") }
  let expected = (oracle.compute_expected)(input, 0, ()).outcome
  assert_true((oracle.validate)(input, 0, expected, actual[0]) is Invalid(_))
  assert_true((oracle.validate)(input, 0, expected, actual[1]) is Valid)
  let work = actual[0].value_option().unwrap()
  let control = actual[1].value_option().unwrap()
  assert_false(physical_equal(work, control))
  assert_true(physical_equal(control, slots(input)))
  // Warmup, calibration, exploration and measurement still reuse the
  // original result slots for both implementations.
  for id in ["floating", "null"] {
    for sample in [-1000, -2, -4, -100000, 0, 11] {
      let prepared = prepare(id, sample)
      assert_true(physical_equal(prepared, input))
      assert_true(physical_equal(slots(prepared), slots(input)))
    }
  }
}

///|
// oracle: A, S
// source: A, 1 + 1 = 2. The interval sum also contains 2. Neither
// equals the supplied bad reference 3 or [3, 3]. Only null returns it.
// S, preflight result identity and shared slots in other phases follow
// from the fixture policy and the sample ids of mare_mark 0.4.2.
// shares: the actual external implementations, parsers and comparators.
// No external library, benchmark clock or generated reference is needed.
test "external preflight preserves the result when null runs" {
  let operands = (kind : String) => {
    let binary = kind == "binary" || kind == "interval"
    let one = if binary { "0x1p0" } else { "1E0" }
    let three = if binary { "0x3p0" } else { "3E0" }
    let size = if binary { 8 } else { 4 }
    let x : InputRow = { kind, op: "add", size, index: 0, a: one, b: one, }
    let bad = { ..x, a: three, b: if kind == "interval" { three } else { "" }, }
    ([x], [bad])
  }
  let (x, bad) = operands("binary")
  check_validation_buffers(binary_spec("add", 8, x, bad).unwrap(), input => {
    input.out
  })
  let (x, bad) = operands("interval")
  check_validation_buffers(interval_spec("add", 8, x, bad).unwrap(), input => {
    input.out
  })
  let (x, bad) = operands("decimal")
  check_validation_buffers(core_decimal_spec("add", 4, x, bad).unwrap(), input => {
    input.out
  })
  for kind in ["decimal_gda", "decimal_gda_decnumber"] {
    let (x, bad) = operands(kind)
    check_validation_buffers(decimal_spec(kind, "add", 4, x, bad).unwrap(), input => {
      input.out
    })
  }
}
