///|
/// The faults of `text`, which must have some.
fn faults_of(text : String, known~ : Array[String] = []) -> Array[String] raise {
  match @crew.parse_plan(text, known) {
    Err(faults) => faults
    Ok(plan) => fail("no fault in \{plan.map(task => task.name).join(", ")}")
  }
}

///|
/// The tasks of `text`, which must have no fault.
fn plan_of(
  text : String,
  known~ : Array[String] = [],
) -> Array[@crew.Planned] raise {
  match @crew.parse_plan(text, known) {
    Ok(plan) => plan
    Err(faults) => fail(faults.join("; "))
  }
}

///|
test "a plan's headers end at the first blank line; its text is kept as written" {
  let plan = plan_of(
    (
      #|=== db
      #|files: src/db, src/schema.sql
      #|engine: codex/o3, claude
      #|role: felix/coder, screen-designer
      #|
      #|First line.
      #|
      #|after: this is text, no header
      #|
      #|=== api
      #|after: db, earlier
      #|
      #|Its task.
    ),
    known=["earlier"],
  )
  let expected : Array[@crew.Planned] = [
    {
      name: "db",
      files: ["src/db", "src/schema.sql"],
      after: [],
      kind: "",
      roles: ["felix/coder", "screen-designer"],
      engines: [
        { engine: Codex, model: Some("o3"), },
        { engine: Claude, model: None, },
      ],
      task: "First line.\n\nafter: this is text, no header",
    },
    {
      name: "api",
      files: [],
      after: ["db", "earlier"],
      kind: "",
      roles: [],
      engines: [],
      task: "Its task.",
    },
  ]
  assert_true(plan == expected)
}

///|
test "every fault of a plan is told at once" {
  let faults = faults_of(
    (
      #|=== twin
      #|
      #|One.
      #|
      #|=== twin
      #|
      #|Two.
      #|
      #|=== lost
      #|after: nowhere
      #|
      #|Text.
      #|
      #|=== odd
      #|colour: red
      #|engine: codex, abacus/x
      #|
      #|Text.
      #|
      #|=== hollow
      #|files: a
    ),
  )
  assert_eq(faults.length(), 5, msg=faults.join("; "))
  for word in ["twin", "nowhere", "colour", "abacus", "hollow"] {
    assert_true(
      faults.iter().any(fault => fault.contains(word)),
      msg="`\{word}` in \{faults.join("; ")}",
    )
  }
  assert_eq(faults_of("").length(), 1)
}

///|
test "a circle is refused, of one task or through others; a diamond is not" {
  assert_eq(faults_of("=== me\nafter: me\n\nText.").length(), 1)
  let faults = faults_of(
    "=== a\nafter: c\n\nA.\n=== b\nafter: a\n\nB.\n=== c\nafter: b\n\nC.\n=== outside\nafter: c\n\nD.",
  )
  assert_eq(faults.length(), 1, msg=faults.join("; "))
  assert_false(faults[0].contains("outside"), msg=faults[0])
  let diamond = plan_of(
    "=== end\nafter: l, r\n\nE.\n=== l\nafter: top\n\nL.\n=== r\nafter: top\n\nR.\n=== top\n\nT.",
  )
  assert_eq(diamond.map(task => task.name), ["end", "l", "r", "top"])
}

///|
test "two tasks clash on a file only when neither comes after the other" {
  let plan = plan_of(
    (
      #|=== first
      #|files: src
      #|
      #|A.
      #|=== middle
      #|after: first
      #|
      #|B.
      #|=== last
      #|after: middle
      #|files: src/api
      #|
      #|C.
      #|=== beside
      #|files: src/api/x.mbt, docs
      #|
      #|D.
    ),
  )
  let warnings = @crew.clashes(plan)
  // `last` is after `first` through `middle`; `beside` is after neither.
  assert_eq(warnings.length(), 2, msg=warnings.join("; "))
  assert_true(warnings[0].contains("first"), msg=warnings[0])
  assert_true(warnings[1].contains("last"), msg=warnings[1])
  assert_true(
    warnings.iter().all(warning => warning.contains("beside")),
    msg=warnings.join("; "),
  )
}

///|
test "text before the first task, a line with no header and a task with no name are faults" {
  let faults = faults_of("Hello.\n=== \nfiles\n\nText.")
  assert_eq(faults.length(), 3, msg=faults.join("; "))
  assert_true(faults[0].contains("before its first"), msg=faults[0])
  assert_true(faults[1].contains("`files` is no header"), msg=faults[1])
  assert_true(faults[2].contains("names no task"), msg=faults[2])
}

///|
test "a choice is written as it is read, and a task keeps its kind" {
  for text in ["codex", "claude/opus"] {
    assert_eq(
      @crew.Choice::parse(text).map(choice => choice.text()),
      Some(text),
    )
  }
  assert_eq(plan_of("=== a\nkind: bugfix\n\nA.")[0].kind, "bugfix")
}
