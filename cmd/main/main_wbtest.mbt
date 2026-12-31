///|
/// The path of the binary, once a test built it.
let built_binary : Ref[String?] = { val: None, }

///|
/// The binary built for native, once for all the tests: the path of its
/// executable.
async fn binary() -> String {
  if built_binary.val is Some(path) {
    return path
  }
  let built = @process.run(
    "moon",
    ["build", "--target", "native", "cmd/main"],
    stdout=Collect,
    stderr=Collect,
  )
  let path = built
    .stdout_text()
    .split("\n")
    .filter_map(line => {
      let line = line.trim()
      if line.has_suffix("main.exe") {
        line.split(" ").to_array().last().map(path => path.to_owned())
      } else {
        None
      }
    })
  guard path.next() is Some(path) else {
    fail("`moon build` named no main.exe: \{built.stdout_text()}")
  }
  built_binary.val = Some(path)
  path
}

///|
/// What the real binary answers `args`: its exit code, stdout and stderr.
async fn run(args : Array[String]) -> (Int32, String, String) {
  let ran = @process.run(
    binary(),
    if args.any(a => a is ("--help" | "--version" | "help")) {
      args
    } else {
      [..args, "--json"]
    },
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=_ => true,
  )
  (ran.exit_code, ran.stdout_text(), ran.stderr_text())
}

///|
async test "doctor answers its findings, exit 0" {
  with_crew(env => {
    // The stand-ins alone: what this host has or lacks is not the test's.
    let env = env.with_only(["rex", "stablehand", "rolesmith"], [
      "codex", "agy", "claude", "kimi",
    ])
    // The store's directory is made.
    let db = "\{env.standin}/data/ringmaster.db"
    let (code, out, err) = env.run(["doctor", "--db", db])
    assert_eq((code, err), (0, ""))
    assert_eq(@json.parse(out), { "findings": [] })
  })
}

///|
async test "--version names the binary and its stamped version" {
  let (code, out, err) = run(["--version"])
  assert_eq((code, err), (0, ""))
  assert_true(out.has_prefix("\{@core.binary} 0.1.0"), msg=out)
}

///|
async test "--help answers the manual's index" {
  let (code, out, err) = run(["--help"])
  assert_eq((code, err), (0, ""))
  assert_eq(out, manual().index())
}

///|
async test "a command there is not is refused: usage, exit 2" {
  let (code, out, err) = run(["nosuch"])
  assert_eq((code, err), (2, ""))
  let answer : @core.Answer = @json.from_json(@json.parse(out))
  guard answer is Refused(faults~, ..) && faults.length() == 1 else {
    fail("not one fault: \{out}")
  }
  assert_eq(faults[0].code, Usage)
  assert_eq(
    faults[0].fix,
    "run `\{@core.binary} --help`, then the command with what it takes",
  )
}

///|
async test "a command given an argument it does not take is refused: its own --help, in message and fix" {
  let (code, out, err) = run(["help", "--bogus", "--json"])
  assert_eq((code, err), (2, ""))
  let answer : @core.Answer = @json.from_json(@json.parse(out))
  guard answer is Refused(faults~, ..) && faults.length() == 1 else {
    fail("not one fault: \{out}")
  }
  let help = "run `\{@core.binary} help --help`"
  assert_eq(faults[0].code, Usage)
  assert_eq(faults[0].fix, "\{help}, then the command with what it takes")
  assert_true(faults[0].message.contains(help), msg=out)
}

///|
test "the manual starts all tasks at once, and lets a director fix only while none waits" {
  let index = manual().index()
  for
    said in [
      "When tasks meet in the code, write the interface they share into each task (`mattpocock-cli help codebase-design`) and start them all at once. Only when it is not decided yet does one worker make it first, the others `--after` it.",
      "You may do a small fix yourself when it takes one try and no task that is ready waits for you.",
    ] {
    assert_true(index.contains(said))
  }
}

///|
test "the manual is whole" {
  @help.check(manual())
}

///|
/// A directory of its own for one test, which `body` uses and the test then
/// removes, given the path of a store in it.
async fn with_store(body : async (String) -> Unit) -> Unit {
  @scratch.with_dir("db", async fn(root) { body("\{root}/ringmaster.db") })
}

///|
/// A write of the thing `id` to the store at `db`, recording its change.
async fn changed(db : String, id : String) -> Unit {
  let store = @db.open(db, migrations=@core.migrations)
  defer store.close()
  store.write(dry_run=false, tx => {
    tx.change(kind="thing", id~, from=None, to=Some(Json::string(id)))
  })
  |> ignore
}

///|
async test "changes --since a cursor answers each change after it once, and db export the store" {
  with_store(db => {
    changed(db, "a")
    let (code, out, err) = run(["changes", "--db", db])
    assert_eq((code, err), (0, ""))
    let answer : @core.Answer = @json.from_json(@json.parse(out))
    guard answer is Changes(changes~, cursor~) && changes.length() == 1 else {
      fail(out)
    }
    changed(db, "b")
    let (_, out, _) = run(["changes", "--db", db, "--since", cursor])
    let after : @core.Answer = @json.from_json(@json.parse(out))
    guard after is Changes(changes~, ..) &&
      changes.length() == 1 &&
      changes[0].contains("\"id\":\"b\"") else {
      fail(out)
    }
    let (code, out, _) = run(["db", "export", "--db", db])
    assert_eq(code, 0)
    assert_true(out.contains("\"tables\":{"), msg=out)
  })
}

///|
async test "a store at a newer version is refused store_newer, exit 4, and not written" {
  with_store(db => {
    @db.open(db, migrations=[..@core.migrations, "SELECT 1"]).close()
    let before = @fs.read_binary(db)
    let (code, out, _) = run(["changes", "--db", db])
    assert_eq(code, 4)
    let answer : @core.Answer = @json.from_json(@json.parse(out))
    guard answer is Refused(faults~, ..) else { fail(out) }
    assert_eq(faults[0].code, StoreNewer)
    assert_eq(@fs.read_binary(db), before)
  })
}

///|
async test "a --since older than the retention is refused cursor_expired, exit 5" {
  with_store(db => {
    changed(db, "a")
    let store = @db.open(db, migrations=@core.migrations)
    store.write(dry_run=false, tx => {
      tx.execute(
        "UPDATE store_config SET value = 0 WHERE key = 'retention_seconds'",
        [],
      )
    })
    |> ignore
    store.close()
    // This write prunes the change before it.
    changed(db, "b")
    let (code, out, _) = run(["changes", "--db", db, "--since", "0"])
    assert_eq(code, 5)
    assert_true(out.contains("\"code\":\"cursor_expired\""), msg=out)
  })
}

///|
async test "a store that cannot be opened is refused bad_store; a cursor not handed out, usage" {
  let (code, out, _) = run(["doctor", "--db", "/dev/null/ringmaster.db"])
  assert_eq(code, 3)
  assert_true(out.contains("\"code\":\"bad_store\""), msg=out)
  with_store(db => {
    assert_eq(run(["changes", "--db", db, "--since", "x"]).0, 2)
    assert_eq(run(["db", "nosuch", "--db", db]).0, 2)
  })
}

///|
/// The core's `Request`, as committed: generated from the manual, whose one
/// writer is the test below.
let request_path : String = "core/request.mbt"

///|
/// The command that writes `core/request.mbt` again from the manual.
let rewrite : String = "RINGMASTER_REQUEST=write moon test --target native -p ringmaster/cmd/main"

///|
async test "core/request.mbt is what the manual generates" {
  let generated = manual().request_source(rewrite~)
  if @env.get_env_var("RINGMASTER_REQUEST") == Some("write") {
    @fs.write_text(request_path, generated)
  }
  // The skeleton's header, while it heads the file, is the skeleton's own
  // line, not the manual's.
  let committed = @fs.read_text(request_path)
  let committed = match committed.split_once("\n\n") {
    Some((first, rest)) if first.has_prefix("// tide-cli skeleton ") &&
      !first.contains("\n") => rest.to_owned()
    _ => committed
  }
  assert_true(
    committed == generated,
    msg="\{request_path} is not what the manual generates: run `\{rewrite}`",
  )
}
