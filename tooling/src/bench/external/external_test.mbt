///|
/// One operand row of the external-baseline input file. `b` is empty for
/// unary operations. Binary operands are exact hexadecimal values
/// (`-0x1fp-3`), decimal operands exact `<coefficient>E<exponent>` strings,
/// so both sides read the same value without rounding.
struct InputRow {
  kind : String
  op : String
  size : Int32
  index : Int32
  a : String
  b : String
}

///|
fn InputRow::case_id(self : InputRow) -> String {
  self.kind + "/" + self.op + "/" + self.size.to_string()
}

///|
fn parse_row(line : StringView) -> InputRow? {
  let fields : Array[StringView] = line.split(" ").collect()
  if fields.length() < 5 {
    return None
  }
  let size = @string.parse_int(fields[2].to_owned()) catch { _ => return None }
  let index = @string.parse_int(fields[3].to_owned()) catch { _ => return None }
  Some({
    kind: fields[0].to_owned(),
    op: fields[1].to_owned(),
    size,
    index,
    a: fields[4].to_owned(),
    b: if fields.length() > 5 {
      fields[5].to_owned()
    } else {
      ""
    },
  })
}

///|
/// Groups the rows of an input (or reference) file by case, in file order,
/// each case ordered by operand index. Comment lines start with `#`.
fn parse_cases(text : String) -> Map[String, Array[InputRow]] {
  let cases : Map[String, Array[InputRow]] = Map([])
  for line in text.split("\n") {
    let trimmed = line.trim()
    if trimmed.is_empty() || trimmed.has_prefix("#") {
      continue
    }
    match parse_row(trimmed) {
      Some(row) =>
        match cases.get(row.case_id()) {
          Some(rows) => rows.push(row)
          None => cases[row.case_id()] = [row]
        }
      None => ()
    }
  }
  for _, rows in cases {
    rows.sort_by_key(row => row.index)
  }
  cases
}

///|
fn parse_case_id(id : String) -> (String, String, Int32)? {
  let parts : Array[StringView] = id.split("/").collect()
  if parts.length() != 3 {
    return None
  }
  let size = @string.parse_int(parts[2].to_owned()) catch { _ => return None }
  Some((parts[0].to_owned(), parts[1].to_owned(), size))
}

///|
fn all_equal(count : Int32, same : (Int32) -> Bool) -> Bool {
  for i in 0..<count {
    if !same(i) {
      return false
    }
  }
  true
}

// ---------------------------------------------------------------------------
// Binary cases
// ---------------------------------------------------------------------------

///|
/// A binary case: parsed operands, the MPFR reference results and a result
/// buffer the timed pass fills (so the timed region allocates no result array).
///
/// `expected` is the canonical text (`canonical_binary`) of the MPFR result of
/// every operand, read from the reference file by the parser of `canonical.mbt`
/// and not by the library; it is what the results are validated against.
/// `expected_values` are the same results as values: only the `null`
/// implementation returns them (so that its output validates). Without a
/// reference file `expected` is the library's own result of an untimed pass:
/// the run is then NOT validated (the runner says so).
struct BinaryCase {
  size : Int32
  count : Int32
  a : Array[@binary.Binary]
  b : Array[@binary.Binary]
  expected : Array[String]
  expected_values : Array[@binary.Binary]
  out : Array[@binary.Binary]
}

///|
fn binary_value(text : String, size : Int32) -> @binary.Binary {
  match @binary.Binary::from_hex(text, size) {
    Ok(value) => value
    Err(_) => abort("cannot read binary operand " + text)
  }
}

///|
fn binary_case(
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
) -> BinaryCase {
  let count = inputs.length()
  let a = inputs.map(row => binary_value(row.a, size))
  let b = inputs.map(row => {
    binary_value(if row.b.is_empty() { row.a } else { row.b }, size)
  })
  let expected = if references.is_empty() {
    inputs.map(_ => "")
  } else {
    references.map(row => {
      match canonical_binary(row.a) {
        Some(text) => text
        None => abort("cannot read the binary reference result " + row.a)
      }
    })
  }
  let expected_values = if references.is_empty() {
    a.copy()
  } else {
    references.map(row => binary_value(row.a, size))
  }
  { size, count, a, b, expected, expected_values, out: a.copy(), }
}

///|
fn binary_function(
  op : String,
) -> ((@binary.Binary, @binary.Binary) -> @binary.Binary)? {
  match op {
    "add" => Some((x, y) => x.add(y))
    "mul" => Some((x, y) => x.mul(y))
    "div" => Some((x, y) => x.div(y))
    "sqrt" => Some((x, _) => x.sqrt())
    "exp" => Some((x, _) => x.exp())
    "ln" => Some((x, _) => x.ln())
    "sin" => Some((x, _) => x.sin())
    _ => None
  }
}

///|
/// The closure of the null implementation: the shape of the operation
/// closures (an indirect call with two arguments), returning its first one. It
/// sits in a `Ref` so that the compiler cannot see its body: a top-level
/// function with a known body is called directly (and may be inlined), while the
/// operation of a case is a closure chosen at run time by the operation name.
let binary_null : Ref[(@binary.Binary, @binary.Binary) -> @binary.Binary] = {
  val: (x, _) => x,
}

///|
/// Compares the canonical text of the reference result with the canonical text
/// of the library's result (`to_hex`): the sign of zero, infinities and NaN are
/// compared, and no reader and no comparison of the library stands between the
/// reference and the verdict.
fn binary_matches(
  expected : Array[String],
  actual : Array[@binary.Binary],
) -> Bool {
  expected.length() == actual.length() &&
  all_equal(expected.length(), i => {
    canonical_binary(actual[i].to_hex()) == Some(expected[i])
  })
}

///|
fn binary_text(values : Array[@binary.Binary]) -> String {
  values.map(value => value.to_hex()).join(",")
}

///|
// Maremark 0.4.2 collects the dataset results before comparing any of
// them. The null loop writes the reference values to the same slots.
// Give floating its own slots only for preflight (sample -1). Calibration,
// warmup and timed batches keep the same workspace and overwrite order.
fn[Input, Item] external_bench(
  id : String,
  operation : String,
  size : Int32,
  unit : String,
  materialize : (@model.GenerationContext[Int32]) -> Input,
  fingerprint : (Input) -> String,
  implementations : Array[@runner.Implementation[Input, Array[Item], Unit]],
  expected : (Input) -> Array[String],
  matches : (Array[String], Array[Item]) -> Bool,
  output_text : (Array[Item]) -> String,
  with_private_output : (Input) -> Input,
) -> @runner.BenchSpec[
  Int32,
  Input,
  Input,
  Array[String],
  Array[Item],
  Unit,
  Array[Item]?,
  Array[Item]?,
] {
  let fixture = @fixture.Fixture::new(
    id + "-fixture",
    "1",
    materialize,
    fingerprint,
    input => input,
    (input, name, sample) => {
      if sample.sample_id == -1 && name == "floating" {
        with_private_output(input)
      } else {
        input
      }
    },
    (_, _) => (),
    @model.SetupPolicy::new(
      PerDataset,
      ExcludedFromMeasurement,
      DatasetWorkspace,
    ),
  )
  let input_text = operation + ":" + size.to_string()
  @runner.BenchSpec::advanced(
    id,
    fixture,
    implementations,
    @runner.OutputSink::keep_last(),
    @experiment.OracleSpec::Reference(
      @experiment.ReferenceOracle::equal(id + "-reference", expected, matches),
    ),
    [size],
    n => n.to_string() + unit,
    1,
    (_, _) => {
      @model.CaseDescriptor::new(operation, [input_text], "stateless", "exact")
    },
    _ => input_text,
    output_text,
    _ => "unit",
    (_, name) => @model.ReplaySpec::new("", [id, name]),
  )
}

///|
fn binary_spec(
  op : String,
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
  version~ : String = "unknown",
) -> @runner.BenchSpec[
  Int32,
  BinaryCase,
  BinaryCase,
  Array[String],
  Array[@binary.Binary],
  Unit,
  Array[@binary.Binary]?,
  Array[@binary.Binary]?,
]? {
  let function = binary_function(op)
  guard function is Some(f) else { return None }
  Some(
    external_bench(
      "external/binary/" + op,
      op,
      size,
      "bit",
      _ => {
        let prepared = binary_case(size, inputs, references)
        if references.is_empty() {
          // No reference file (the quick check): the preflight compares two
          // untimed evaluations of the same function.
          for i in 0..<prepared.count {
            let value = f(prepared.a[i], prepared.b[i])
            prepared.expected_values[i] = value
            prepared.expected[i] = match canonical_binary(value.to_hex()) {
              Some(text) => text
              None => abort("cannot read the printed result " + value.to_hex())
            }
          }
        }
        prepared
      },
      input => op + ":" + input.size.to_string() + ":" + input.count.to_string(),
      [
        @runner.Implementation::stateless("floating", version, input => {
          for i in 0..<input.count {
            input.out[i] = f(input.a[i], input.b[i])
          }
          @model.OperationResult::completed(input.out, ())
        }),
        // The null of the case: the same loop through the same closure call,
        // with the library call removed. It reads `expected_values` and
        // stores an existing value so that its output validates.
        @runner.Implementation::stateless("null", version, input => {
          for i in 0..<input.count {
            input.out[i] = (binary_null.val)(
              input.expected_values[i],
              input.b[i],
            )
          }
          @model.OperationResult::completed(input.out, ())
        }),
      ],
      input => input.expected,
      binary_matches,
      binary_text,
      (input : BinaryCase) => { ..input, out: input.out.copy(), },
    ),
  )
}

// ---------------------------------------------------------------------------
// Decimal cases
// ---------------------------------------------------------------------------

///|
/// `expected` is the canonical text (`canonical_decimal`) of the libmpdec result
/// of every operand (sign, coefficient and exponent: the cohort is compared);
/// `expected_values` serve the `null` implementation only. See `BinaryCase`.
struct DecimalCase {
  size : Int32
  count : Int32
  context : @gda.GdaContext
  a : Array[@gda.Decimal]
  b : Array[@gda.Decimal]
  expected : Array[String]
  expected_values : Array[@gda.Decimal]
  out : Array[@gda.Decimal]
}

///|
fn decimal_context(size : Int32) -> @gda.GdaContext {
  @gda.GdaContext::new(
    precision=size,
    rounding=HalfEven,
    e_min=-999999,
    e_max=999999,
  )
}

///|
fn decimal_value(text : String, context : @gda.GdaContext) -> @gda.Decimal {
  @gda.to_number(text, context).value()
}

///|
fn decimal_case(
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
) -> DecimalCase {
  let context = decimal_context(size)
  let a = inputs.map(row => decimal_value(row.a, context))
  let b = inputs.map(row => {
    decimal_value(if row.b.is_empty() { row.a } else { row.b }, context)
  })
  let expected = if references.is_empty() {
    inputs.map(_ => "")
  } else {
    references.map(row => {
      match canonical_decimal(row.a) {
        Some(text) => text
        None => abort("cannot read the decimal reference result " + row.a)
      }
    })
  }
  let expected_values = if references.is_empty() {
    a.copy()
  } else {
    references.map(row => decimal_value(row.a, context))
  }
  {
    size,
    count: inputs.length(),
    context,
    a,
    b,
    expected,
    expected_values,
    out: a.copy(),
  }
}

///|
fn decimal_function(
  op : String,
) -> ((@gda.Decimal, @gda.Decimal, @gda.GdaContext) -> @gda.Decimal)? {
  match op {
    "add" => Some((x, y, c) => @gda.add(x, y, c).value())
    "mul" => Some((x, y, c) => @gda.multiply(x, y, c).value())
    "div" => Some((x, y, c) => @gda.divide(x, y, c).value())
    "sqrt" => Some((x, _, c) => @gda.sqrt(x, c).value())
    "exp" => Some((x, _, c) => @gda.exp(x, c).value())
    "ln" => Some((x, _, c) => @gda.ln(x, c).value())
    _ => None
  }
}

///|
/// See `binary_null`.
let decimal_null : Ref[
  (@gda.Decimal, @gda.Decimal, @gda.GdaContext) -> @gda.Decimal,
] = { val: (x, _, _) => x, }

///|
/// See `binary_matches`: canonical text of the libmpdec result against the
/// canonical text of the library's result, so that the cohort (trailing zeros),
/// the sign of zero and NaN are compared.
fn decimal_matches(
  expected : Array[String],
  actual : Array[@gda.Decimal],
) -> Bool {
  expected.length() == actual.length() &&
  all_equal(expected.length(), i => {
    canonical_decimal(actual[i].to_string()) == Some(expected[i])
  })
}

///|
fn decimal_text(values : Array[@gda.Decimal]) -> String {
  values.map(value => value.to_string()).join(",")
}

///|
/// `kind` is `decimal_gda` or `decimal_gda_decnumber`: the same package and operands, measured against libmpdec
/// or against decNumber (the reference file decides which).
fn decimal_spec(
  kind : String,
  op : String,
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
  version~ : String = "unknown",
) -> @runner.BenchSpec[
  Int32,
  DecimalCase,
  DecimalCase,
  Array[String],
  Array[@gda.Decimal],
  Unit,
  Array[@gda.Decimal]?,
  Array[@gda.Decimal]?,
]? {
  let function = decimal_function(op)
  guard function is Some(f) else { return None }
  Some(
    external_bench(
      "external/" + kind + "/" + op,
      op,
      size,
      "digit",
      _ => {
        let prepared = decimal_case(size, inputs, references)
        if references.is_empty() {
          for i in 0..<prepared.count {
            let value = f(prepared.a[i], prepared.b[i], prepared.context)
            prepared.expected_values[i] = value
            prepared.expected[i] = match canonical_decimal(value.to_string()) {
              Some(text) => text
              None =>
                abort("cannot read the printed result " + value.to_string())
            }
          }
        }
        prepared
      },
      input => op + ":" + input.size.to_string() + ":" + input.count.to_string(),
      [
        @runner.Implementation::stateless("floating", version, input => {
          for i in 0..<input.count {
            input.out[i] = f(input.a[i], input.b[i], input.context)
          }
          @model.OperationResult::completed(input.out, ())
        }),
        @runner.Implementation::stateless("null", version, input => {
          for i in 0..<input.count {
            input.out[i] = (decimal_null.val)(
              input.expected_values[i],
              input.b[i],
              input.context,
            )
          }
          @model.OperationResult::completed(input.out, ())
        }),
      ],
      input => input.expected,
      decimal_matches,
      decimal_text,
      (input : DecimalCase) => { ..input, out: input.out.copy(), },
    ),
  )
}

// ---------------------------------------------------------------------------
// Interval cases
// ---------------------------------------------------------------------------

///|
/// An interval case: every operand `x` of the input is the interval `[x, x + ulp]` (`ulp` of the precision
/// `size`), not a point, because a point takes a shortcut in the package. `expected` is the canonical text of the
/// two endpoints of the MPFI result, `lower upper`, read by the parser of `canonical.mbt`.
struct IntervalCase {
  size : Int32
  count : Int32
  a : Array[@ivl.Interval]
  b : Array[@ivl.Interval]
  expected : Array[String]
  expected_values : Array[@ivl.Interval]
  out : Array[@ivl.Interval]
}

///|
fn interval_operand(text : String, size : Int32) -> @ivl.Interval {
  let low = binary_value(text, size)
  let high = low.next_up_ctx(@binary.BinaryContext::new(precision=size)).0
  @ivl.Interval::from_bounds(low, high, precision=size)
}

///|
fn interval_bounds_text(value : @ivl.Interval) -> String {
  match
    (
      canonical_binary(value.lower_bound().to_hex()),
      canonical_binary(value.upper_bound().to_hex()),
    ) {
    (Some(low), Some(high)) => low + " " + high
    _ => "unreadable " + value.lower_bound().to_hex()
  }
}

///|
fn interval_case(
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
) -> IntervalCase {
  let count = inputs.length()
  let a = inputs.map(row => interval_operand(row.a, size))
  let b = inputs.map(row => {
    interval_operand(if row.b.is_empty() { row.a } else { row.b }, size)
  })
  let expected = if references.is_empty() {
    inputs.map(_ => "")
  } else {
    references.map(row => {
      match (canonical_binary(row.a), canonical_binary(row.b)) {
        (Some(low), Some(high)) => low + " " + high
        _ => abort("cannot read the interval reference result " + row.a)
      }
    })
  }
  let expected_values = if references.is_empty() {
    a.copy()
  } else {
    references.map(row => {
      let low = binary_value(row.a, size)
      let high = binary_value(row.b, size)
      if low.compare(high) > 0 {
        abort(
          "the reference result of " +
          row.case_id() +
          " operand " +
          row.index.to_string() +
          " has its lower end above its upper end",
        )
      }
      @ivl.Interval::from_bounds(low, high, precision=size)
    })
  }
  { size, count, a, b, expected, expected_values, out: a.copy(), }
}

///|
fn interval_function(
  op : String,
) -> ((@ivl.Interval, @ivl.Interval) -> @ivl.Interval)? {
  match op {
    "add" => Some((x, y) => x.add(y))
    "mul" => Some((x, y) => x.mul(y))
    "div" => Some((x, y) => x.div(y))
    "sqrt" => Some((x, _) => x.sqrt())
    "exp" => Some((x, _) => x.exp())
    "ln" => Some((x, _) => x.ln())
    "sin" => Some((x, _) => x.sin())
    _ => None
  }
}

///|
/// See `binary_null`.
let interval_null : Ref[(@ivl.Interval, @ivl.Interval) -> @ivl.Interval] = {
  val: (x, _) => x,
}

///|
/// Canonical text of both endpoints against the endpoints of the library's result: MPFI and the package
/// must both round the lower end down and the upper end up, so the enclosures agree to the last bit.
fn interval_matches(
  expected : Array[String],
  actual : Array[@ivl.Interval],
) -> Bool {
  expected.length() == actual.length() &&
  all_equal(expected.length(), i => {
    interval_bounds_text(actual[i]) == expected[i]
  })
}

///|
fn interval_text(values : Array[@ivl.Interval]) -> String {
  values.map(interval_bounds_text).join(",")
}

///|
fn interval_spec(
  op : String,
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
  version~ : String = "unknown",
) -> @runner.BenchSpec[
  Int32,
  IntervalCase,
  IntervalCase,
  Array[String],
  Array[@ivl.Interval],
  Unit,
  Array[@ivl.Interval]?,
  Array[@ivl.Interval]?,
]? {
  let function = interval_function(op)
  guard function is Some(f) else { return None }
  Some(
    external_bench(
      "external/interval/" + op,
      op,
      size,
      "bit",
      _ => {
        let prepared = interval_case(size, inputs, references)
        if references.is_empty() {
          for i in 0..<prepared.count {
            let value = f(prepared.a[i], prepared.b[i])
            prepared.expected_values[i] = value
            prepared.expected[i] = interval_bounds_text(value)
          }
        }
        prepared
      },
      input => op + ":" + input.size.to_string() + ":" + input.count.to_string(),
      [
        @runner.Implementation::stateless("floating", version, input => {
          for i in 0..<input.count {
            input.out[i] = f(input.a[i], input.b[i])
          }
          @model.OperationResult::completed(input.out, ())
        }),
        @runner.Implementation::stateless("null", version, input => {
          for i in 0..<input.count {
            input.out[i] = (interval_null.val)(
              input.expected_values[i],
              input.b[i],
            )
          }
          @model.OperationResult::completed(input.out, ())
        }),
      ],
      input => input.expected,
      interval_matches,
      interval_text,
      (input : IntervalCase) => { ..input, out: input.out.copy(), },
    ),
  )
}

// ---------------------------------------------------------------------------
// Decimal cases of the `decimal` package (IEEE context)
// ---------------------------------------------------------------------------

///|
/// A case of the `decimal` package, against libmpdec in the IEEE context of the same precision (see
/// `tools/external_baseline.c`, `libmpdec_context`): `DecimalContext::new(precision=size)`, round half even,
/// `e_max = max(999999, 1000 * size)`, `e_min = 1 - e_max`, clamp.
struct CoreDecimalCase {
  size : Int32
  count : Int32
  context : @decimal_core.DecimalContext
  a : Array[@decimal_core.Decimal]
  b : Array[@decimal_core.Decimal]
  expected : Array[String]
  expected_values : Array[@decimal_core.Decimal]
  out : Array[@decimal_core.Decimal]
}

///|
fn core_decimal_context(size : Int32) -> @decimal_core.DecimalContext {
  @decimal_core.DecimalContext::new(precision=size)
}

///|
fn core_decimal_value(
  text : String,
  context : @decimal_core.DecimalContext,
) -> @decimal_core.Decimal {
  @decimal_core.Decimal::from_string_ctx(text, context).0
}

///|
fn core_decimal_case(
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
) -> CoreDecimalCase {
  let context = core_decimal_context(size)
  let a = inputs.map(row => core_decimal_value(row.a, context))
  let b = inputs.map(row => {
    core_decimal_value(if row.b.is_empty() { row.a } else { row.b }, context)
  })
  let expected = if references.is_empty() {
    inputs.map(_ => "")
  } else {
    references.map(row => {
      match canonical_decimal(row.a) {
        Some(text) => text
        None => abort("cannot read the decimal reference result " + row.a)
      }
    })
  }
  let expected_values = if references.is_empty() {
    a.copy()
  } else {
    references.map(row => core_decimal_value(row.a, context))
  }
  {
    size,
    count: inputs.length(),
    context,
    a,
    b,
    expected,
    expected_values,
    out: a.copy(),
  }
}

///|
fn core_decimal_flagged(
  op : String,
) -> ((
  @decimal_core.Decimal,
  @decimal_core.Decimal,
  @decimal_core.DecimalContext,
) -> (@decimal_core.Decimal, @decimal_core.DecimalFlags))? {
  match op {
    "add" => Some((x, y, c) => x.add_ctx(y, c))
    "mul" => Some((x, y, c) => x.mul_ctx(y, c))
    "div" => Some((x, y, c) => x.div_ctx(y, c))
    "sqrt" => Some((x, _, c) => x.sqrt_ctx(c))
    "exp" => Some((x, _, c) => x.exp_ctx(c))
    "ln" => Some((x, _, c) => x.ln_ctx(c))
    _ => None
  }
}

///|
fn core_decimal_function(
  op : String,
) -> ((
  @decimal_core.Decimal,
  @decimal_core.Decimal,
  @decimal_core.DecimalContext,
) -> @decimal_core.Decimal)? {
  match core_decimal_flagged(op) {
    Some(f) => Some((x, y, c) => f(x, y, c).0)
    None => None
  }
}

///|
/// See `binary_null`.
let core_decimal_null : Ref[
  (@decimal_core.Decimal, @decimal_core.Decimal, @decimal_core.DecimalContext) -> @decimal_core.Decimal,
] = { val: (x, _, _) => x, }

///|
/// See `decimal_matches`.
fn core_decimal_matches(
  expected : Array[String],
  actual : Array[@decimal_core.Decimal],
) -> Bool {
  expected.length() == actual.length() &&
  all_equal(expected.length(), i => {
    canonical_decimal(actual[i].to_string()) == Some(expected[i])
  })
}

///|
fn core_decimal_text(values : Array[@decimal_core.Decimal]) -> String {
  values.map(value => value.to_string()).join(",")
}

///|
fn core_decimal_spec(
  op : String,
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
  version~ : String = "unknown",
) -> @runner.BenchSpec[
  Int32,
  CoreDecimalCase,
  CoreDecimalCase,
  Array[String],
  Array[@decimal_core.Decimal],
  Unit,
  Array[@decimal_core.Decimal]?,
  Array[@decimal_core.Decimal]?,
]? {
  let function = core_decimal_function(op)
  guard function is Some(f) else { return None }
  Some(
    external_bench(
      "external/decimal/" + op,
      op,
      size,
      "digit",
      _ => {
        let prepared = core_decimal_case(size, inputs, references)
        if references.is_empty() {
          for i in 0..<prepared.count {
            let value = f(prepared.a[i], prepared.b[i], prepared.context)
            prepared.expected_values[i] = value
            prepared.expected[i] = match canonical_decimal(value.to_string()) {
              Some(text) => text
              None =>
                abort("cannot read the printed result " + value.to_string())
            }
          }
        }
        prepared
      },
      input => op + ":" + input.size.to_string() + ":" + input.count.to_string(),
      [
        @runner.Implementation::stateless("floating", version, input => {
          for i in 0..<input.count {
            input.out[i] = f(input.a[i], input.b[i], input.context)
          }
          @model.OperationResult::completed(input.out, ())
        }),
        @runner.Implementation::stateless("null", version, input => {
          for i in 0..<input.count {
            input.out[i] = (core_decimal_null.val)(
              input.expected_values[i],
              input.b[i],
              input.context,
            )
          }
          @model.OperationResult::completed(input.out, ())
        }),
      ],
      input => input.expected,
      core_decimal_matches,
      core_decimal_text,
      (input : CoreDecimalCase) => { ..input, out: input.out.copy(), },
    ),
  )
}

// ---------------------------------------------------------------------------
// The probe: an untimed pass of every case against the reference results
// ---------------------------------------------------------------------------

///|
/// How many operands of the case differ from the reference result, by one comparison per operand.
fn count_mismatches(count : Int32, same : (Int32) -> Bool) -> Int32 {
  let mut differing = 0
  for i in 0..<count {
    if !same(i) {
      differing += 1
    }
  }
  differing
}

///|
/// A check case `<kind>_check` (see `check_rows` of tools/external_baseline.py) is the case of its kind with
/// other operands; it is probed and never timed.
fn base_kind(kind : String) -> String {
  if kind.has_suffix("_check") {
    kind[0:kind.length() - 6].to_owned()
  } else {
    kind
  }
}

///|
/// The verdict of the probe for one case: `("ok", "")`, `("mismatch", "<n> of <m> operands")` or
/// `("unsupported", "<why>")` when the library refuses the case (the `not_computed` flag of an elementary
/// function of the `decimal` package whose context is outside the limits of the certified functions, a precision above their limit). The
/// results are compared with the reference results, so the references must be given.
fn probe_case(
  kind : String,
  op : String,
  size : Int32,
  inputs : Array[InputRow],
  references : Array[InputRow],
) -> (String, String) {
  guard !references.is_empty() else {
    abort(
      "the probe compares with the reference results: none given for " + kind,
    )
  }
  let total = inputs.length()
  let verdict = (differing : Int32) => {
    if differing == 0 {
      ("ok", "")
    } else {
      (
        "mismatch",
        differing.to_string() + " of " + total.to_string() + " operands",
      )
    }
  }
  match base_kind(kind) {
    "binary" =>
      match binary_function(op) {
        Some(f) => {
          let prepared = binary_case(size, inputs, references)
          verdict(
            count_mismatches(total, i => {
              binary_matches([prepared.expected[i]], [
                f(prepared.a[i], prepared.b[i]),
              ])
            }),
          )
        }
        None => ("unsupported", "no operation " + op)
      }
    "decimal_gda" | "decimal_gda_decnumber" =>
      match decimal_function(op) {
        Some(f) => {
          let prepared = decimal_case(size, inputs, references)
          verdict(
            count_mismatches(total, i => {
              decimal_matches([prepared.expected[i]], [
                f(prepared.a[i], prepared.b[i], prepared.context),
              ])
            }),
          )
        }
        None => ("unsupported", "no operation " + op)
      }
    "interval" =>
      match interval_function(op) {
        Some(f) => {
          // a reference whose lower end is above its upper end is no enclosure: a mismatch that names the case
          let swapped = references
            .filter(row => {
              binary_value(row.a, size).compare(binary_value(row.b, size)) > 0
            })
            .length()
          if swapped > 0 {
            return (
              "mismatch",
              swapped.to_string() +
              " reference results have the lower end above the upper end",
            )
          }
          let prepared = interval_case(size, inputs, references)
          verdict(
            count_mismatches(total, i => {
              interval_matches([prepared.expected[i]], [
                f(prepared.a[i], prepared.b[i]),
              ])
            }),
          )
        }
        None => ("unsupported", "no operation " + op)
      }
    "decimal" =>
      match core_decimal_flagged(op) {
        Some(f) => {
          let prepared = core_decimal_case(size, inputs, references)
          let refused = total > 0 &&
            f(prepared.a[0], prepared.b[0], prepared.context).1.not_computed()
          if refused {
            (
              "unsupported",
              "the result is not computed (flag not_computed) in the default context of " +
              size.to_string() +
              " digits, e_max " +
              prepared.context.e_max().to_string() +
              "; the certified elementary functions accept e_max up to 999999",
            )
          } else {
            verdict(
              count_mismatches(total, i => {
                core_decimal_matches([prepared.expected[i]], [
                  f(prepared.a[i], prepared.b[i], prepared.context).0,
                ])
              }),
            )
          }
        }
        None => ("unsupported", "no operation " + op)
      }
    _ => abort("unknown kind " + kind)
  }
}

///|
// oracle: A
// source: grouping written out from the three-row input text: two cases (binary/add/53 with rows 0 and 1,
//   decimal_gda/sqrt/16 with one row and an empty second operand), and the case id binary/add/53 reads as
//   (binary, add, 53)
// shares: nothing: parse_cases and parse_case_id are the code under test; the input text and the expected groups are literals
test "external input rows group by case" {
  let text =
    #|# external-baseline inputs
    #|binary add 53 1 0x1fp-3 -0x15p-2
    #|binary add 53 0 0x13p-3 0x11p-2
    #|decimal_gda sqrt 16 0 1234567890123456E-14
  let cases = parse_cases(text)
  assert_eq(cases.length(), 2)
  let add = cases.get("binary/add/53").unwrap()
  assert_eq(add.map(row => row.index), [0, 1])
  assert_eq(add[1].b, "-0x15p-2")
  assert_eq(cases.get("decimal_gda/sqrt/16").unwrap()[0].b, "")
  assert_eq(parse_case_id("binary/add/53"), Some(("binary", "add", 53)))
  assert_eq(parse_case_id("binary/add"), None)
}

///|
// oracle: A, S
// source: A: the verdicts on the operation names are written out (add and sin are known to the binary plan, nope is
//   not; mul is known to the decimal plan, sin is not). Both implementations carry the supplied version.
//   S: the plans compile
// shares: parse_cases (reads the rows of the written operand text), binary_spec, decimal_spec and BenchSpec::compile
//   (the code under test)
test "external binary and decimal_gda plans compile" {
  let binary = parse_cases(
      (
        #|binary add 8 0 0xa5p0 0x93p-1
        #|binary add 8 1 0xc1p-2 -0xb7p-3
      ),
    )
    .get("binary/add/8")
    .unwrap()
  let bits = binary_spec("add", 8, binary, [], version="test-build")
    .unwrap()
    .compile()
    .unwrap()
  assert_eq(bits.case.implementations.map(item => (item.id, item.version)), [
    ("floating", "test-build"),
    ("null", "test-build"),
  ])
  assert_true(binary_spec("sin", 8, binary, []) is Some(_))
  assert_true(binary_spec("nope", 8, binary, []) is None)
  let decimal = parse_cases("decimal_gda mul 4 0 1234E-3 5678E-2")
    .get("decimal_gda/mul/4")
    .unwrap()
  let gda = decimal_spec(
      "decimal_gda",
      "mul",
      4,
      decimal,
      [],
      version="test-build",
    )
    .unwrap()
    .compile()
    .unwrap()
  assert_eq(gda.case.implementations.map(item => (item.id, item.version)), [
    ("floating", "test-build"),
    ("null", "test-build"),
  ])
  assert_true(decimal_spec("decimal_gda", "sin", 4, decimal, []) is None)
}

///|
// oracle: A
// source: 0xa5p-3 is 165/8 = 20.625 (written as the double 165.0 / 8.0, exact in binary64), and 1234E-3 prints as
//   1.234 (the decimal text written out)
// shares: Binary::from_double and Binary::compare (build and compare the expected binary value), Decimal::to_string
//   (prints the decimal value)
test "external operand parsing is exact" {
  let value = binary_value("0xa5p-3", 8)
  let expected = @binary.Binary::from_double(165.0 / 8.0, precision=8)
  assert_eq(value.compare(expected), 0)
  let context = decimal_context(4)
  assert_eq(decimal_value("1234E-3", context).to_string(), "1.234")
}

///|
// Oracle: level A (expected texts written out by hand, not produced by the
// library).
// oracle: A
// source: expected texts written out by hand (0b11p-1 is 3/2, the sign of zero and the cohort 12E-1 against 120E-2 are
//   part of the text); the verdicts are written, none is produced by the library
// shares: Binary::from_double, Binary::zero and neg, decimal_value (build the values that are matched against the
//   written texts)
test "external validation compares text: the sign of zero, the cohort and a wrong value fail" {
  let one_and_a_half = @binary.Binary::from_double(1.5, precision=8)
  assert_true(binary_matches(["0b11p-1"], [one_and_a_half]))
  assert_false(binary_matches(["0b11p-2"], [one_and_a_half]))
  assert_false(binary_matches(["-0b11p-1"], [one_and_a_half]))
  assert_false(binary_matches([], [one_and_a_half]))
  let zero = @binary.Binary::zero(precision=8)
  assert_true(binary_matches(["0"], [zero]))
  assert_false(binary_matches(["-0"], [zero]))
  assert_true(binary_matches(["-0"], [zero.neg()]))
  assert_false(binary_matches(["0"], [zero.neg()]))
  let context = decimal_context(4)
  let twelve_tenths = decimal_value("12E-1", context)
  let one_point_twenty = decimal_value("120E-2", context)
  assert_true(decimal_matches(["12E-1"], [twelve_tenths]))
  assert_true(decimal_matches(["120E-2"], [one_point_twenty]))
  // equal as numbers, different cohort: not a match
  assert_false(decimal_matches(["12E-1"], [one_point_twenty]))
  assert_false(decimal_matches(["120E-2"], [twelve_tenths]))
  assert_false(decimal_matches(["13E-1"], [twelve_tenths]))
}

///|
// oracle: A
// source: 0xa5p-3 is 165/8 = 20.625 and its ulp at 8 bits is 1/8, so the upper end is 166/8 = 83/4 = 0xa6p-3;
//   as canonical text the lower end is the odd integer 165 = 0b10100101 with exponent -3 and the upper end the odd
//   integer 83 = 0b1010011 with exponent -2 (derived by hand)
// shares: interval_operand, interval_bounds_text and canonical_binary (the code under test)
test "interval operands are the interval from a number to the next number" {
  assert_eq(
    interval_bounds_text(interval_operand("0xa5p-3", 8)),
    "0b10100101p-3 0b1010011p-2",
  )
}

///|
// oracle: A
// source: the references are written out by hand. Binary at 8 bits: 20.625 + 73.5 = 94.125, which lies between 94 and
//   94.5 (the spacing of 8-bit numbers between 64 and 128 is 1/2) and rounds to 94 = 0x2fp1. Interval: the sum of
//   [20.625, 20.75] and [73.5, 74] is [94.125, 94.75], rounded outwards to [94, 95] = 0x2fp1 and 0x5fp0. Decimal at
//   4 digits: 1.234 + 56.78 = 58.014, which rounds to 58.01 = 5801E-2 (half even; the dropped digit is 4); in the
//   decimal kinds the cohort is part of the text; a reference whose two ends are swapped is no enclosure
// shares: probe_case and the case builders (the code under test); every expected text is a literal
test "the probe agrees with a reference and counts the operands that differ" {
  let row = (kind, a, b) => { kind, op: "add", size: 8, index: 0, a, b, }
  let binary = [row("binary", "0xa5p-3", "0x93p-1")]
  assert_eq(
    probe_case("binary", "add", 8, binary, [row("binary", "0x2fp1", "")]),
    ("ok", ""),
  )
  assert_eq(
    probe_case("binary", "add", 8, binary, [row("binary", "0x5fp0", "")]),
    ("mismatch", "1 of 1 operands"),
  )
  let interval = [row("interval", "0xa5p-3", "0x93p-1")]
  assert_eq(
    probe_case("interval", "add", 8, interval, [
      row("interval", "0x2fp1", "0x5fp0"),
    ]),
    ("ok", ""),
  )
  // the two ends of the reference swapped (0x5fp0 above 0x2fp1): a mismatch, not an abort
  assert_eq(
    probe_case("interval", "add", 8, interval, [
      row("interval", "0x5fp0", "0x2fp1"),
    ]),
    ("mismatch", "1 reference results have the lower end above the upper end"),
  )
  // one end 1 ulp too tight: not the enclosure MPFI would give
  assert_eq(
    probe_case("interval", "add", 8, interval, [
      row("interval", "0x2fp1", "0x2fp1"),
    ]),
    ("mismatch", "1 of 1 operands"),
  )
  let decimal = (kind : String) => {
    kind,
    op: "add",
    size: 4,
    index: 0,
    a: "1234E-3",
    b: "5678E-2",
  }
  let reference = (kind : String, text : String) => {
    kind,
    op: "add",
    size: 4,
    index: 0,
    a: text,
    b: "",
  }
  for kind in ["decimal", "decimal_gda", "decimal_gda_decnumber"] {
    assert_eq(
      probe_case(kind, "add", 4, [decimal(kind)], [reference(kind, "5801E-2")]),
      ("ok", ""),
    )
    assert_eq(
      probe_case(kind, "add", 4, [decimal(kind)], [reference(kind, "5802E-2")]),
      ("mismatch", "1 of 1 operands"),
    )
    // the same value in another cohort is a different text
    assert_eq(
      probe_case(kind, "add", 4, [decimal(kind)], [reference(kind, "58010E-3")]),
      ("mismatch", "1 of 1 operands"),
    )
  }
}

///|
// oracle: A
// source: the default context of a precision n has e_max = max(999999, 1000 n) and e_min = 1 - e_max
//   (IEEE 754-2019 3.3, and the documented default of DecimalContext::new), which is 999999 for 16, 34 and 100 digits
//   and 1000000 for 1000; the certified elementary functions no longer refuse an e_max above 999999 (#967), so exp
//   and ln at 1000 digits are computed: the verdict is a comparison with the written reference, not "unsupported"
//   (the reference here is the operand itself, which is not exp(1) or ln(2), so the verdict is "mismatch")
// shares: core_decimal_context and probe_case (the code under test)
test "the decimal context of a row, and the two elementary cells that the package now computes" {
  for size in [16, 34, 100, 1000] {
    let context = core_decimal_context(size)
    let e_max = if 1000 * size > 999999 { 1000 * size } else { 999999 }
    assert_eq(context.e_max(), e_max)
    assert_eq(context.e_min(), 1 - e_max)
    assert_eq(context.precision(), size)
  }
  let operand = [
    { kind: "decimal", op: "exp", size: 1000, index: 0, a: "1E0", b: "", },
  ]
  let computed = probe_case("decimal", "exp", 1000, operand, operand)
  assert_eq(computed.0, "mismatch")
  let ln = [
    { kind: "decimal", op: "ln", size: 1000, index: 0, a: "2E0", b: "", },
  ]
  assert_eq(probe_case("decimal", "ln", 1000, ln, ln).0, "mismatch")
}

///|
// oracle: A, S
// source: A: the verdicts on the operation names are written out (add and sin are known to the interval plan, mul to the
//   decimal plan, sin is not and nope is neither). The version is supplied by the driver or unknown.
//   S: the plans compile
// shares: parse_cases (reads the rows of the written operand text), interval_spec, core_decimal_spec and
//   BenchSpec::compile (the code under test)
test "external interval and decimal plans compile" {
  let interval = parse_cases(
      (
        #|interval add 8 0 0xa5p-3 0x93p-1
        #|interval add 8 1 0xc1p-2 -0xb7p-3
      ),
    )
    .get("interval/add/8")
    .unwrap()
  let ranges = interval_spec("add", 8, interval, [], version="test-build")
    .unwrap()
    .compile()
    .unwrap()
  assert_eq(ranges.case.implementations.map(item => (item.id, item.version)), [
    ("floating", "test-build"),
    ("null", "test-build"),
  ])
  let fallback = interval_spec("sin", 8, interval, []).unwrap()
  assert_eq(fallback.case.implementations.map(item => item.version), [
    "unknown", "unknown",
  ])
  assert_true(interval_spec("nope", 8, interval, []) is None)
  let decimal = parse_cases("decimal mul 4 0 1234E-3 5678E-2")
    .get("decimal/mul/4")
    .unwrap()
  let ieee = core_decimal_spec("mul", 4, decimal, [], version="test-build")
    .unwrap()
    .compile()
    .unwrap()
  assert_eq(ieee.case.implementations.map(item => (item.id, item.version)), [
    ("floating", "test-build"),
    ("null", "test-build"),
  ])
  assert_true(core_decimal_spec("sin", 4, decimal, []) is None)
}

///|
// oracle: A
// source: at 4 digits 1000 + 0.5 = 1000.5 is an exact tie between 1000 and 1001 and rounds half even to 1000 (even
//   last digit), while 1001 + 0.5 = 1001.5 is a tie between 1001 and 1002 and rounds to 1002; a half up reference
//   says 1001 for the first (derived by hand); the check kinds run as the kind they check
// shares: probe_case and base_kind (the code under test)
test "the check rows tell half even from half up in every decimal kind" {
  let row = (kind : String, index : Int32, a : String, b : String) => {
    kind,
    op: "add",
    size: 4,
    index,
    a,
    b,
  }
  for
    kind in [
      "decimal_check", "decimal_gda_check", "decimal_gda_decnumber_check",
    ] {
    let inputs = [
      row(kind, 0, "1000E0", "5E-1"),
      row(kind, 1, "1001E0", "5E-1"),
    ]
    let half_even = [row(kind, 0, "1000E0", ""), row(kind, 1, "1002E0", "")]
    assert_eq(probe_case(kind, "add", 4, inputs, half_even), ("ok", ""))
    let half_up = [row(kind, 0, "1001E0", ""), row(kind, 1, "1002E0", "")]
    assert_eq(
      probe_case(kind, "add", 4, inputs, half_up),
      ("mismatch", "1 of 2 operands"),
    )
  }
  assert_eq(base_kind("binary_check"), "binary")
  assert_eq(base_kind("interval"), "interval")
}
