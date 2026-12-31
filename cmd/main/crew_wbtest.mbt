///|
/// Isolated environment for one crew test: its own SQLite store, stand-in state
/// directory, and PATH with `tests/standins` first.
priv struct CrewEnv {
  exe : String
  db : String
  standin : String
  path : String
}

///|
async fn with_crew(body : async (CrewEnv) -> Unit) -> Unit {
  let exe = binary()
  let standins = @fs.realpath("tests/standins")
  let base_path = @env.get_env_var("PATH").unwrap_or("/usr/bin:/bin")
  let path = "\{standins}:\{base_path}"
  @scratch.with_dir("crew", async fn(root) {
    let standin = "\{root}/standin"
    @fs.mkdir(standin, recursive=true, allow_existing=true)
    let env = { exe, db: "\{root}/ringmaster.db", standin, path, }
    body(env)
    // The director's own pane is never split, typed at, read or closed.
    for line in env.calls().split("\n") {
      assert_false(
        line.contains("-b block:0") || line.contains("close block:0"),
        msg=line.to_owned(),
      )
    }
  })
}

///|
async fn CrewEnv::run(
  self : CrewEnv,
  args : Array[String],
  rex_block~ : String = "block:0",
  json~ : Bool = true,
) -> (Int32, String, String) {
  let extra_env : Map[String, String] = {
    "RINGMASTER_DB": self.db,
    "REX_BLOCK": rex_block,
    "STANDIN_DIR": self.standin,
    "PATH": self.path,
    // The engines' records of sessions are looked for here.
    "HOME": self.standin,
  }
  let ran = @process.run(
    self.exe,
    if json {
      [..args, "--json"]
    } else {
      args
    },
    extra_env~,
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=_ => true,
  )
  (ran.exit_code, ran.stdout_text(), ran.stderr_text())
}

///|
async fn CrewEnv::words(
  self : CrewEnv,
  args : Array[String],
  exit~ : Int32 = 0,
) -> String {
  let (code, out, err) = self.run([..args, "--db", self.db], json=false)
  assert_eq((code, err), (exit, ""), msg=out)
  out.trim().to_owned()
}

///|
async fn CrewEnv::set_status(
  self : CrewEnv,
  block : String,
  status : String,
) -> Unit {
  @fs.write_text("\{self.standin}/\{block}.status", status)
}

///|
async fn CrewEnv::set_screen(
  self : CrewEnv,
  block : String,
  screen : String,
) -> Unit {
  @fs.write_text("\{self.standin}/\{block}.screen", screen)
}

///|
async fn CrewEnv::set_picks(self : CrewEnv, picks : String) -> Unit {
  @fs.write_text("\{self.standin}/picks", picks)
}

///|
/// Books the accounts named, a line each, at their limit.
async fn CrewEnv::set_limited(self : CrewEnv, accounts : String) -> Unit {
  @fs.write_text("\{self.standin}/limited", accounts)
}

///|
async fn CrewEnv::read_opt(self : CrewEnv, name : String) -> String {
  let path = "\{self.standin}/\{name}"
  if @fs.exists(path) {
    @fs.read_text(path)
  } else {
    ""
  }
}

///|
async fn CrewEnv::calls(self : CrewEnv) -> String {
  self.read_opt("calls")
}

///|
async fn CrewEnv::sent(self : CrewEnv, block : String) -> String {
  self.read_opt("\{block}.sent")
}

///|
async fn CrewEnv::keys(self : CrewEnv, block : String) -> String {
  self.read_opt("\{block}.keys")
}

///|
async fn CrewEnv::block_exists(self : CrewEnv, block : String) -> Bool {
  @fs.exists("\{self.standin}/\{block}.status")
}

///|
fn parse_obj(text : String) -> Map[String, Json] raise {
  guard @json.parse(text) is Object(obj) else { fail("not an object: \{text}") }
  obj
}

///|
fn obj_str(obj : Map[String, Json], key : String) -> String raise {
  guard obj.get(key) is Some(String(val)) else {
    fail("expected string `\{key}` in \{Json::object(obj).stringify()}")
  }
  val
}

///|
fn obj_arr(obj : Map[String, Json], key : String) -> Array[Json] raise {
  guard obj.get(key) is Some(Array(val)) else {
    fail("expected array `\{key}` in \{Json::object(obj).stringify()}")
  }
  val
}

///|
fn obj_bool(obj : Map[String, Json], key : String) -> Bool raise {
  match obj.get(key) {
    Some(True) => true
    Some(False) => false
    _ => fail("expected bool `\{key}` in \{Json::object(obj).stringify()}")
  }
}

///|
fn as_obj(json : Json) -> Map[String, Json] raise {
  guard json is Object(obj) else {
    fail("expected object: \{json.stringify()}")
  }
  obj
}

///|
async test "start answers the worker and logs the stablehand run line" {
  with_crew(env => {
    let (code, out, err) = env.run([
      "start", "--crew", "login page", "--name", "api", "--task", "Add health endpoint",
      "--file", "src/api",
    ])
    assert_eq((code, err), (0, ""))
    let obj = parse_obj(out)
    assert_eq(obj_str(obj, "worker"), "1")
    assert_eq(obj_str(obj, "name"), "api")
    assert_eq(obj_str(obj, "engine"), "codex")
    assert_eq(obj_str(obj, "account"), "codex-1")
    assert_eq(obj_str(obj, "block"), "block:1")
    assert_eq(obj_str(obj, "state"), "working")
    assert_eq(obj.get("result"), Some(Json::null()))
    assert_eq(obj_arr(obj, "files"), [Json::string("src/api")])
    assert_eq(obj_arr(obj, "warnings"), [])
    let calls = env.calls()
    assert_true(
      calls.contains("rex window new login page -s block:0"),
      msg=calls,
    )
    assert_true(
      calls.contains(
        "stablehand run --account codex-1 -- codex --dangerously-bypass-approvals-and-sandbox",
      ),
      msg=calls,
    )
  })
}

///|
async test "list folds only closed reports into one last line unless asked for all" {
  with_crew(env => {
    env.planned(
      "\{chain}\n\n=== docs\n\nWrite docs.\n\n=== tests\n\nTest.\n\n=== review\n\nReview.",
    )
    |> ignore
    assert_eq(env.ok(["list"])["closed"], Json::number(0))
    for name in ["db", "docs", "tests"] {
      env.ok(["done", name, "--result", "ready"]) |> ignore
    }
    env.ok(["ask", "review", "--question", "Which cases?"]) |> ignore
    env.ok(["stop", "--worker", "db", "--worker", "docs"]) |> ignore
    let listed = env.ok(["list"])
    assert_eq(states(listed, "workers"), [
      "api:queued", "ui:queued", "tests:done", "review:asking",
    ])
    assert_eq(listed["closed"], Json::number(2))
    assert_eq(obj_arr(listed, "closed_names"), [
      Json::string("db"),
      Json::string("docs"),
    ])
    let words = env.words(["list"])
    assert_eq(words.split("\n").count(), 5, msg=words)
    assert_true(words.contains("after api (queued)"), msg=words)
    assert_true(words.has_suffix("\n2 done, panes closed: db, docs"), msg=words)
    let all = env.ok(["list", "--all"])
    assert_eq(all.keys().to_array(), ["workers"])
    assert_eq(states(all, "workers"), [
      "db:done", "api:queued", "ui:queued", "docs:done", "tests:done", "review:asking",
    ])
    let words = env.words(["list", "--all"])
    assert_eq(words.split("\n").count(), 6, msg=words)
    assert_true(words.has_prefix("worker 1 \"db\": done"), msg=words)
    assert_true(env.words(["list", "--help"]).contains("--all"))
  })
}

///|
async test "list drops a wholly closed crew and an empty list says no tasks" {
  with_crew(env => {
    assert_eq(env.words(["list"]), "no tasks")
    env.planned("=== api\n\nBuild.") |> ignore
    env.ok(["done", "api", "--result", "Built"]) |> ignore
    env.ok(["stop", "--worker", "api"]) |> ignore
    assert_eq(env.words(["list"]), "no tasks")
    assert_eq(env.words(["list", "--all"]), "no tasks")
    assert_eq(env.ok(["list"])["closed"], Json::number(0))
    let all : Json = { "workers": [] }
    assert_eq(Json::object(env.ok(["list", "--all"])), all)
    env.ok(["start", "--crew", "other", "--name", "ui", "--task", "Draw."])
    |> ignore
    let listed = env.ok(["list"])
    assert_eq(states(listed, "workers"), ["ui:working"])
    assert_eq(obj_arr(listed, "closed_names"), [])
    assert_eq(states(env.ok(["list", "--all"]), "workers"), ["ui:working"])
  })
}

///|
async test "a queued start names what it waits for and no tab" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.") |> ignore
    let words = env.words([
      "start", "--crew", "shop", "--name", "ui", "--after", "api", "--task", "Draw.",
    ])
    assert_eq(words, "worker 2 \"ui\": queued, after api (working)")
    assert_eq(env.opened().length(), 1)
  })
}

///|
async test "list tends a working worker alongside an open report without listing tabs" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.\n\n=== ui\n\nDraw.") |> ignore
    env.ok(["done", "api", "--result", "Built."]) |> ignore
    @fs.write_text(
      "\{env.standin}/block:2.process",
      "{\"last_exit\":{\"exit_code\":1}}",
    )
    let before = env.calls().length()
    assert_eq(states(env.ok(["list"]), "workers"), ["api:done", "ui:exited"])
    let calls = env.calls()[before:].to_owned()
    assert_true(calls.contains("rex block call -b block:1 size"), msg=calls)
    assert_false(calls.contains("rex window ls"), msg=calls)
    assert_true(env.block_exists("block:1"))
  })
}

///|
async test "a report survives closing its pane in Rex, and a Rex outage leaves it open" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.\n\n=== db\n\nMigrate.") |> ignore
    env.ok(["done", "api", "--result", "Built."]) |> ignore
    env.ok(["done", "db", "--result", "Migrated."]) |> ignore
    @fs.write_text("\{env.standin}/rex.fail", "temporarily unavailable")
    assert_eq(env.ok(["list"])["closed"], Json::number(0))
    @fs.remove("\{env.standin}/rex.fail")
    @fs.remove("\{env.standin}/block:1.status")
    let answer = env.ok(["wait"])
    assert_eq(states(answer, "events"), ["api:done", "db:done"])
    let api = as_obj(obj_arr(answer, "events")[0])
    assert_eq(obj_str(api, "result"), "Built.")
    assert_eq(obj_str(api, "block"), "")
    assert_eq(
      obj_str(answer, "stop_command"),
      "ringmaster stop --worker 2 --db '\{env.db}'",
    )
    let listed = env.ok(["list"])
    assert_eq(states(listed, "workers"), ["db:done"])
    assert_eq(listed["closed"], Json::number(1))
    assert_false(env.calls().contains("rex block close"))
    @fs.remove("\{env.standin}/block:2.status")
    let shown = env.words(["show", "db"])
    assert_false(shown.contains("awaiting review"), msg=shown)
    assert_true(shown.contains("Migrated."), msg=shown)
    assert_false(env.ok(["wait"]).contains("stop_command"))
  })
}

///|
async test "a worker is exited only when Rex says so: not from its own pane, nor in an outage, and one found alive works again" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.\n\n=== db\n\nMigrate.") |> ignore
    let (code, out, err) = env.run(["show", "1"], rex_block="block:1")
    assert_eq((code, err), (0, ""), msg=out)
    assert_eq(obj_str(parse_obj(out), "state"), "working")
    @fs.write_text("\{env.standin}/rex.fail", "temporarily unavailable")
    assert_eq(states(env.ok(["list"]), "workers"), ["api:working", "db:working"])
    @fs.remove("\{env.standin}/rex.fail")

    let ended = "\{env.standin}/block:1.process"
    @fs.write_text(ended, "{\"last_exit\":{\"exit_code\":1}}")
    @fs.remove("\{env.standin}/block:2.status")
    let gone = ["api:exited", "db:exited"]
    assert_eq(states(env.ok(["list"]), "workers"), gone)
    // An outage, or its own look, says as little of one that is exited.
    @fs.remove(ended)
    @fs.write_text("\{env.standin}/rex.fail", "temporarily unavailable")
    assert_eq(states(env.ok(["list"]), "workers"), gone)
    @fs.remove("\{env.standin}/rex.fail")
    let back = ["api:working", "db:exited"]
    assert_eq(states(env.ok(["list"]), "workers"), back)
    env.ok(["tell", "api", "--text", "Go on."]) |> ignore
    assert_true(env.sent("block:1").contains("Go on."))
  })
}

///|
async test "an open report with no run end says nothing about its age" {
  with_crew(env => {
    let store = @db.open(env.db, migrations=@core.migrations[:6].to_owned())
    store.write(dry_run=false, tx => {
      tx.execute(
        "INSERT INTO workers (director, crew, name, engine, dir, block, files, task, state, result, started_at) VALUES ('block:0', 'shop', 'api', 'codex', '.', 'block:1', '[]', 'Build', 'done', 'Ready', 1)",
        [],
      )
    })
    |> ignore
    store.close()
    env.set_status("block:1", "idle")
    assert_eq(
      env.words(["list"]),
      "worker 1 \"api\": awaiting review (pane open), on codex",
    )
    let worker = env.listed("api")
    assert_eq(worker["reported_at"], Json::null())
    assert_false(worker.contains("report_age_seconds"))
  })
}

///|
async test "a version 6 store uses only the last run end for the report age" {
  with_crew(env => {
    let store = @db.open(env.db, migrations=@core.migrations[:6].to_owned())
    let at = @env.now().reinterpret_as_int64() - 5410000L
    store.write(dry_run=false, tx => {
      tx.execute(
        "INSERT INTO workers (director, crew, name, engine, dir, block, files, task, state, result, started_at) VALUES ('block:0', 'shop', 'api', 'codex', '.', 'block:1', '[]', 'Build it', 'done', 'Built it', 1), ('block:0', 'shop', 'db', 'codex', '.', '', '[]', 'Migrate', 'done', 'Migrated', 1)",
        [],
      )
      tx.execute(
        "INSERT INTO runs (worker, engine, started_at, resumed_at, ended_at, outcome) VALUES (1, 'codex', 1, 1, ?, 'limited'), (1, 'codex', 1, 1, ?, 'done'), (2, 'codex', 1, 1, ?, 'done')",
        [Int64(at - 900000L), Int64(at), Int64(at - 300000L)],
      )
      // A later revision in the change log does not change the run end.
      tx.change(
        kind="worker",
        id="1",
        from=Some({ "state": "done", "result": "First" }),
        to=Some({ "state": "done", "result": "Built it" }),
      )
    })
    |> ignore
    store.close()
    env.set_status("block:1", "idle")
    for
      args in [["list"], ["list", "--all"], ["show", "api"], ["log"], ["wait"]] {
      let words = env.words(args)
      assert_true(
        words.contains("awaiting review (pane open, reported 1h 30m ago)"),
        msg=words,
      )
    }
    let stats = env.words(["stats", "--crew", "shop"])
    assert_true(stats.contains("worker 1 \"api\": done,"), msg=stats)
    assert_false(stats.contains("awaiting review"), msg=stats)
    let log = env.ok(["log"])
    assert_eq(states(log, "workers"), ["api:done", "db:done"])
    let api = as_obj(obj_arr(log, "workers")[0])
    assert_eq(api["reported_at"], Json::number(at.to_double()))
    assert_eq(obj_str(api, "result"), "Built it")
    let db = as_obj(obj_arr(log, "workers")[1])
    assert_eq(obj_str(db, "result"), "Migrated")
    assert_eq(db["reported_at"], Json::number((at - 300000L).to_double()))
    let words = env.words(["done", "1", "--result", "Revised"])
    assert_true(
      words.contains("awaiting review (pane open, reported "),
      msg=words,
    )
    assert_true(words.contains("s ago)"), msg=words)
    let refusal = env.words(["retry", "1"], exit=2)
    assert_true(refusal.contains("awaiting review"), msg=refusal)
    let working = env.ok(["tell", "api", "--text", "One more check"])
    assert_eq(obj_str(working, "state"), "working")
    assert_eq(working["reported_at"], Json::null())
    assert_false(working.contains("report_age_seconds"))
    env.ok(["done", "1", "--result", "Revised and checked"]) |> ignore
    env.ok(["stop", "--worker", "1"]) |> ignore
    let words = env.words(["log"])
    assert_true(words.contains("worker 1 \"api\": done,"), msg=words)
    assert_true(words.contains("Revised and checked"), msg=words)
    assert_false(words.contains("awaiting review"), msg=words)
  })
}

///|
async test "wait keeps a one-command RINGMASTER_DB in the stop command" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.") |> ignore
    env.ok(["done", "api", "--result", "Ready"]) |> ignore
    let (code, words, err) = env.run(["wait"], json=false)
    assert_eq((code, err), (0, ""))
    let stop = "ringmaster stop --worker 1 --db '\{env.db}'"
    assert_true(words.trim().has_suffix(stop), msg=words)
    assert_eq(obj_str(env.ok(["wait"]), "stop_command"), stop)
    // The default is local to this test. Even when the paths coincide,
    // only an invocation without the variable may omit the option.
    let db = "\{env.standin}/ringmaster/ringmaster.db"
    let other = { ..env, db, }
    other.planned("=== other\n\nCheck.") |> ignore
    other.ok(["done", "other", "--result", "Ready"]) |> ignore
    let vars : Map[String, String] = {
      "XDG_DATA_HOME": env.standin,
      "HOME": env.standin,
      "PATH": env.path,
      "REX_BLOCK": "block:0",
      "STANDIN_DIR": env.standin,
    }
    let plain = "ringmaster stop --worker 1"
    // Another store is named with no variable set, too.
    for
      one in [
        (db, plain),
        (env.db, "\{plain} --db '\{env.db}'"),
        (db, "\{plain} --db '\{db}'"),
      ] {
      let (db, expected) = one
      let ran = @process.run(
        env.exe,
        ["wait", "--db", db, "--json"],
        inherit_env=false,
        extra_env=vars,
        stdout=Collect,
        stderr=Collect,
      )
      assert_eq(obj_str(parse_obj(ran.stdout_text()), "stop_command"), expected)
      if db == env.db {
        vars["RINGMASTER_DB"] = db
      }
    }
  })
}

///|
async test "wait ends with all the open reports and a stop command, even on timeout" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.\n\n=== db\n\nMigrate.\n\n=== ui\n\nDraw.")
    |> ignore
    env.ok(["done", "api", "--result", "First report"]) |> ignore
    let words = env.words(["wait"])
    assert_true(words.contains("First report"), msg=words)
    assert_true(
      words.has_suffix(
        "worker 1 \"api\"\nringmaster stop --worker 1 --db '\{env.db}'",
      ),
      msg=words,
    )
    env.ok(["done", "db", "--result", "Next report"]) |> ignore
    let stop = "ringmaster stop --worker 1 --worker 2 --db '\{env.db}'"
    let end = "worker 1 \"api\", worker 2 \"db\"\n\{stop}"
    let words = env.words(["wait", "--worker", "db"])
    assert_true(words.contains("Next report"), msg=words)
    assert_false(words.contains("First report"), msg=words)
    assert_true(words.has_suffix(end), msg=words)
    let words = env.words(["wait", "--all", "--timeout", "0"], exit=19)
    assert_true(words.has_prefix("no news") && words.has_suffix(end), msg=words)
    let json = env.ok(["wait", "--worker", "api"])
    assert_eq(obj_arr(json, "events"), [])
    assert_eq(obj_str(json, "stop_command"), stop)
    let here = @fs.realpath(".")
    let review : Json = [
      { "worker": "1", "name": "api", "dir": here },
      { "worker": "2", "name": "db", "dir": here },
    ]
    assert_eq(json["awaiting_review"], review)
    assert_false(env.calls().contains("rex block close"))
    // An explicit store different from the shell's must travel with the
    // command, even when its path needs quoting.
    let db = "\{env.standin}/owner's store"
    let other = { ..env, db, }
    other.ok(["start", "--crew", "other", "--name", "api", "--task", "Check"])
    |> ignore
    other.ok(["done", "1", "--result", "OK"]) |> ignore
    let answer = env.ok(["wait", "--db", db])
    assert_eq(
      obj_str(answer, "stop_command"),
      "ringmaster stop --worker 1 --db '\{env.standin}/owner'\\''s store'",
    )
    env.ok(["tell", "api", "--text", "Check it again."]) |> ignore
    env.ok(["stop", "--worker", "db"]) |> ignore
    env.ok(["ask", "ui", "--question", "Red?"]) |> ignore
    let words = env.words(["wait"])
    assert_true(words.contains("Red?"), msg=words)
    assert_false(words.contains("ringmaster stop"), msg=words)
    let json = env.ok(["wait", "--worker", "ui"])
    assert_eq(obj_arr(json, "awaiting_review"), [])
    assert_false(json.contains("stop_command"))
    assert_true(env.block_exists("block:1"))
    assert_false(env.block_exists("block:2"))
  })
}

///|
/// Run an action after Rex creates the pane but before it returns its id.
async fn CrewEnv::while_opening(self : CrewEnv, action : String) -> CrewEnv {
  let bin = "\{self.standin}/bin"
  let real = @fs.realpath("tests/standins/rex")
  @fs.mkdir(bin)
  @fs.write_text(
    "\{bin}/rex",
    (
      $|#!/bin/sh
      $|set -e
      $|'\{real}' "$@"
      $|if [ "$1 $2" = 'window new' ] || [ "$1" = split ]; then
      $|  \{action}
      $|fi
    ),
    create_mode=CreateOrTruncate,
    permission=0o755,
  )
  { ..self, path: "\{bin}:\{self.path}", }
}

///|
async test "stop while Rex opens a pane closes it and leaves the worker stopped" {
  with_crew(env => {
    let stop =
      $|'\{env.exe}' stop --worker 1 --db "$RINGMASTER_DB" --json >"$STANDIN_DIR/stopped"
    let env = env.while_opening(stop)
    let started = env.ok([
      "start", "--crew", "shop", "--name", "fast", "--task", "Work.",
    ])
    let stopped = parse_obj(env.read_opt("stopped"))
    assert_eq(obj_arr(stopped, "stopped"), [Json::string("1")])
    assert_eq(obj_str(started, "state"), "stopped")
    assert_false(started.contains("tab"))
    assert_false(env.block_exists("block:1"))
    assert_true(env.calls().contains("rex block close block:1"))
  })
}

///|
async test "a worker reporting before Rex answers start keeps its pane and one event" {
  with_crew(env => {
    let report =
      $|REX_BLOCK=block:1 '\{env.exe}' done 1 --result Ready --db "$RINGMASTER_DB" --json >"$STANDIN_DIR/done"
      $|'\{env.exe}' wait --timeout 0 --db "$RINGMASTER_DB" --json >"$STANDIN_DIR/wait"
    let env = env.while_opening(report)
    let started = env.ok([
      "start", "--crew", "shop", "--name", "fast", "--task", "Report.",
    ])
    assert_true(env.block_exists("block:1"))
    assert_eq(obj_str(started, "block"), "block:1")
    assert_eq(obj_str(started, "result"), "Ready")
    assert_eq(obj_str(started, "engine"), "codex")
    let first = parse_obj(env.read_opt("wait"))
    assert_eq(states(first, "events"), ["fast:done"])
    let stop = "ringmaster stop --worker 1 --db '\{env.db}'"
    assert_eq(obj_str(first, "stop_command"), stop)
    let again = env.ok(["wait"])
    assert_eq(obj_arr(again, "events"), [])
    assert_eq(obj_str(again, "stop_command"), stop)
    env.ok(["tell", "fast", "--text", "One more."]) |> ignore
    assert_true(env.sent("block:1").contains("One more."))
  })
}

///|
async test "done then wait tells the event once" {
  with_crew(env => {
    let (code, _, err) = env.run([
      "start", "--crew", "login page", "--name", "w1", "--task", "Implement feature",
    ])
    assert_eq((code, err), (0, ""))

    let (code, out, err) = env.run([
      "done", "1", "--result", "implemented and tested",
    ])
    assert_eq((code, err), (0, ""))
    let done_obj = parse_obj(out)
    assert_eq(obj_str(done_obj, "state"), "done")
    assert_eq(obj_str(done_obj, "result"), "implemented and tested")

    let (code, out, err) = env.run(["wait"])
    assert_eq((code, err), (0, ""))
    let w1 = parse_obj(out)
    assert_eq(obj_bool(w1, "timed_out"), false)
    assert_eq(obj_arr(w1, "working"), [])
    let events = obj_arr(w1, "events")
    assert_eq(events.length(), 1)
    let ev = as_obj(events[0])
    assert_eq(obj_str(ev, "worker"), "1")
    assert_eq(obj_str(ev, "state"), "done")
    assert_eq(obj_str(ev, "result"), "implemented and tested")

    // A second wait sees no untold event.
    let (code, out, err) = env.run(["wait"])
    assert_eq((code, err), (0, ""))
    let w2 = parse_obj(out)
    assert_eq(obj_bool(w2, "timed_out"), false)
    assert_eq(obj_arr(w2, "events"), [])
    assert_eq(obj_arr(w2, "working"), [])
  })
}

///|
async test "ask then tell" {
  with_crew(env => {
    let (code, _, err) = env.run([
      "start", "--crew", "login page", "--name", "designer", "--task", "Choose output format",
    ])
    assert_eq((code, err), (0, ""))

    let (code, out, err) = env.run([
      "ask", "designer", "--question", "JSON or YAML?",
    ])
    assert_eq((code, err), (0, ""))
    let ask_obj = parse_obj(out)
    assert_eq(obj_str(ask_obj, "state"), "asking")
    assert_eq(obj_str(ask_obj, "result"), "JSON or YAML?")

    let (code, out, err) = env.run(["wait"])
    assert_eq((code, err), (0, ""))
    let events = obj_arr(parse_obj(out), "events")
    assert_eq(events.length(), 1)
    let ev = as_obj(events[0])
    assert_eq(obj_str(ev, "state"), "asking")
    assert_eq(obj_str(ev, "result"), "JSON or YAML?")

    let (code, out, err) = env.run(["tell", "designer", "--text", "Use JSON."])
    assert_eq((code, err), (0, ""))
    let tell_obj = parse_obj(out)
    assert_eq(obj_str(tell_obj, "state"), "working")
    assert_eq(tell_obj.get("result"), Some(Json::null()))

    let sent = env.sent("block:1")
    assert_true(sent.contains("Use JSON."), msg=sent)
    assert_true(env.keys("block:1").contains("enter"), msg=env.keys("block:1"))

    // Next report after tell is surfaced again.
    let (code, _, err) = env.run(["done", "designer", "--result", "used JSON"])
    assert_eq((code, err), (0, ""))
    let (code, out, err) = env.run(["wait"])
    assert_eq((code, err), (0, ""))
    let events2 = obj_arr(parse_obj(out), "events")
    assert_eq(events2.length(), 1)
    assert_eq(obj_str(as_obj(events2[0]), "result"), "used JSON")
  })
}

///|
async test "wait answers a trust dialog by keys" {
  with_crew(env => {
    let (code, _, err) = env.run([
      "start", "--crew", "login page", "--name", "trusty", "--task", "Check trust",
      "--engine", "claude",
    ])
    assert_eq((code, err), (0, ""))

    let claude_trust =
      #| Trust this folder?
      #|
      #| /private/tmp/x
      #|
      #| Files here can run code without asking. Learn more
      #|
      #| ❯ No, exit
      #|   Yes, I trust this folder
      #|
      #| enter to confirm · esc to cancel
    env.set_status("block:1", "idle")
    env.set_screen("block:1", claude_trust)

    let mut wait_res : (Int32, String, String) = (-1, "", "")
    @async.with_task_group(group => {
      let waiter = group.spawn(() => env.run(["wait", "--timeout", "10"]))
      group.spawn_bg(() => {
        for _ in 0..<100 {
          if env.keys("block:1").contains("down\nenter\n") {
            env.set_screen("block:1", "Working...\n")
            env.set_status("block:1", "working")
            let _ = env.run(["done", "1", "--result", "trusted"])
            return
          }
          @async.sleep(50)
        }
      })
      wait_res = waiter.wait()
    })

    let (code, out, err) = wait_res
    assert_eq((code, err), (0, ""))
    let events = obj_arr(parse_obj(out), "events")
    assert_eq(events.length(), 1)
    assert_eq(obj_str(as_obj(events[0]), "state"), "done")
    assert_eq(obj_str(as_obj(events[0]), "result"), "trusted")
    let keys = env.keys("block:1")
    assert_true(keys.has_prefix("down\nenter\n"), msg=keys)
    let calls = env.calls()
    assert_true(calls.contains("rex send-key -b block:1 down"), msg=calls)
    assert_true(calls.contains("rex send-key -b block:1 enter"), msg=calls)
  })
}

///|
async test "kimi is typed its task once it takes text, before what its director tells it" {
  with_crew(env => {
    env.set_picks("kimi kimi-1\n")
    // It asks a person something as the two commands look at it.
    let env = env.while_opening(
      "printf blocked >\"$STANDIN_DIR/block:1.status\"",
    )
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        env.ok([
          "start", "--crew", "login page", "--name", "api", "--task", "Work", "--engine",
          "kimi/k3",
        ])
        |> ignore
      })
      while !(env.ok(["list"]).get("workers")
            is Some(Array([{ "state": "working", .. }]))) {
        @async.sleep(50)
      }
      group.spawn_bg(() => {
        env.ok(["tell", "api", "--text", "Use JSON."]) |> ignore
      })
      @async.sleep(500)
      assert_eq(env.sent("block:1"), "")
      env.set_status("block:1", "idle")
    })
    let calls = env.calls()
    assert_true(
      calls.contains(
        "stablehand run --account kimi-1 -- kimi --auto --model k3\n",
      ),
      msg=calls,
    )
    let sent = env.sent("block:1")
    assert_true(sent.has_prefix("\u{1b}[200~ringmaster run 1-"), msg=sent)
    assert_eq(sent.split("ringmaster run ").count(), 2, msg=sent)
    assert_true(
      sent.find("TASK").unwrap() < sent.find("Use JSON.").unwrap(),
      msg=sent,
    )
    // Its record is found by the prompt, and its subagent's beside it.
    guard sent.find("ringmaster run ") is Some(at) &&
      sent.find(": you are") is Some(end) else {
      fail(sent)
    }
    let agents = "\{env.standin}/.kimi-code/sessions/wd_x/session_1/agents"
    let used =
      #|{"type":"usage.record","model":"k3","usage":{"inputOther":20,"output":7,"inputCacheRead":100,"inputCacheCreation":0}}
    for agent, prompt in { "main": sent[at:end].to_owned(), "agent-0": "Look" } {
      @fs.mkdir("\{agents}/\{agent}", recursive=true)
      @fs.write_text(
        "\{agents}/\{agent}/wire.jsonl",
        "{\"text\":\"\{prompt}: you are\"}\n\{used}\n",
      )
    }
    let stats = env.words(["stats", "--crew", "login page"])
    assert_true(stats.contains("54 new tokens, 200 cached"), msg=stats)
  })
}

///|
async test "wait nudges a pane that is idle with no report, then says silent" {
  with_crew(env => {
    let (code, _, err) = env.run([
      "start", "--crew", "login page", "--name", "quiet", "--task", "Finish quietly",
    ])
    assert_eq((code, err), (0, ""))

    env.set_status("block:1", "idle")
    env.set_screen("block:1", "Ready.\n")

    let (code, out, err) = env.run(["wait", "--timeout", "20"])
    assert_eq((code, err), (0, ""))
    let obj = parse_obj(out)
    assert_eq(obj_bool(obj, "timed_out"), false)
    let events = obj_arr(obj, "events")
    assert_eq(events.length(), 1)
    let ev = as_obj(events[0])
    assert_eq(obj_str(ev, "worker"), "1")
    assert_eq(obj_str(ev, "state"), "silent")
    let sent = env.sent("block:1")
    assert_true(sent.contains("You stopped without a report"), msg=sent)
    assert_true(env.calls().contains("rex send -b block:1"), msg=env.calls())
  })
}

///|
async fn CrewEnv::limited_mover(self : CrewEnv) -> Unit {
  self.set_picks("codex codex-1\nagy agy-1\n")
  let started = self.ok([
    "start", "--crew", "login page", "--name", "mover", "--task", "Big refactor",
  ])
  assert_eq(obj_str(started, "engine"), "codex")
  assert_eq(obj_str(started, "account"), "codex-1")
  assert_eq(obj_str(started, "block"), "block:1")
  self.set_status("block:1", "idle")
  self.set_screen(
    "block:1", "Error: You've hit your usage limit. Try again later.\n",
  )
}

///|
async test "a limited worker reporting during handover keeps its old pane for tell" {
  with_crew(env => {
    env.limited_mover()
    let report =
      $|REX_BLOCK=block:1 '\{env.exe}' done 1 --result Ready --db "$RINGMASTER_DB" --json >"$STANDIN_DIR/done"
    let env = env.while_opening(report)
    let answer = env.ok(["wait", "--timeout", "0"])
    assert_eq(states(answer, "events"), ["mover:done"])
    let event = as_obj(obj_arr(answer, "events")[0])
    assert_eq(obj_str(event, "block"), "block:1")
    assert_eq(obj_str(event, "result"), "Ready")
    assert_true(env.block_exists("block:1"))
    assert_false(env.block_exists("block:2"))
    assert_true(env.calls().contains("rex block close block:2"))
    env.ok(["tell", "mover", "--text", "Check it again."]) |> ignore
    assert_true(env.sent("block:1").contains("Check it again."))
  })
}

///|
async test "wait restarts a limited worker on the next pick" {
  with_crew(env => {
    env.limited_mover()
    let mut wait_res : (Int32, String, String) = (-1, "", "")
    @async.with_task_group(group => {
      let waiter = group.spawn(() => env.run(["wait", "--timeout", "10"]))
      group.spawn_bg(() => {
        for _ in 0..<100 {
          if !env.block_exists("block:1") && env.block_exists("block:2") {
            let _ = env.run(["done", "1", "--result", "finished on agy"])
            return
          }
          @async.sleep(50)
        }
      })
      wait_res = waiter.wait()
    })

    let (code, out, err) = wait_res
    assert_eq((code, err), (0, ""))
    let events = obj_arr(parse_obj(out), "events")
    assert_eq(events.length(), 1)
    let ev = as_obj(events[0])
    assert_eq(obj_str(ev, "worker"), "1")
    assert_eq(obj_str(ev, "engine"), "agy")
    assert_eq(obj_str(ev, "account"), "agy-1")
    assert_eq(obj_str(ev, "block"), "block:2")
    assert_eq(obj_str(ev, "state"), "done")
    assert_eq(obj_str(ev, "result"), "finished on agy")
    assert_false(env.block_exists("block:1"))
    assert_true(env.block_exists("block:2"))
    let calls = env.calls()
    assert_true(calls.contains("rex block close block:1\n"), msg=calls)
    assert_false(calls.contains("rex block close block:2"), msg=calls)
    assert_true(calls.contains("stablehand limit codex-1"), msg=calls)
    assert_true(
      calls.contains("stablehand run --account agy-1 -- agy"),
      msg=calls,
    )
  })
}

///|
async test "a crew fills holes in earlier tabs without splitting the full last tab" {
  with_crew(env => {
    let tasks = Array::makei(12, i => "=== w\{i + 1}\n\nWork.")
    env.planned(tasks.join("\n\n")) |> ignore
    let calls = env.calls()
    for id in [1, 5, 9] {
      assert_true(
        calls.contains("rex block rename block:\{id} w\{id}\n"),
        msg=calls,
      )
    }
    for i in 0..<12 {
      assert_eq(env.read_opt("block:\{i + 1}.window"), "window:\{i / 4 + 1}")
    }
    // The first two tabs have room. The largest pane of the first wins.
    env.ok(["done", "1", "--result", "Ready."]) |> ignore
    env.ok(["stop", "--worker", "1", "--worker", "5"]) |> ignore
    @fs.write_text("\{env.standin}/block:3.size", "200 50\n")
    let start = name => {
      ["start", "--crew", "shop", "--name", name, "--task", "Work"]
    }
    assert_eq(obj_str(env.ok(start("left")), "tab"), "shop")
    assert_eq(env.read_opt("block:13.window"), "window:1")
    assert_true(
      env.opened()[12].has_prefix("rex split -b block:3 --split=right"),
    )
    let words = env.words(start("right"))
    assert_eq(env.read_opt("block:14.window"), "window:2")
    assert_true(words.contains("in the tab \"shop 2\""), msg=words)
    assert_eq(env.read_opt(".next_window"), "3\n")
  })
}

///|
async test "tab capacity counts other panes and another crew keeps its own tab" {
  with_crew(env => {
    env.planned("=== a\n\nA\n\n=== b\n\nB\n\n=== c\n\nC") |> ignore
    env.ok(["start", "--crew", "shop 2", "--name", "x", "--task", "X"])
    |> ignore
    assert_eq(env.read_opt("block:4.window"), "window:2")
    // A person moved a pane into the crew's first tab and renamed it.
    env.ok(["start", "--crew", "shop 2", "--name", "y", "--task", "Y"])
    |> ignore
    @fs.write_text("\{env.standin}/block:5.window", "window:1")
    @fs.write_text("\{env.standin}/window:1.label", "renamed")
    let added = env.ok(["start", "--crew", "shop", "--name", "d", "--task", "D"])
    assert_eq(obj_str(added, "tab"), "shop")
    assert_eq(env.read_opt("block:6.window"), "window:3")
    @fs.write_text("\{env.standin}/block:5.window", "window:2")
    let next = env.ok(["start", "--crew", "shop", "--name", "e", "--task", "E"])
    assert_eq(obj_str(next, "tab"), "renamed")
    assert_eq(env.read_opt("block:7.window"), "window:1")
  })
}

///|
async test "two starts after the middle tab closed share one unused tab name" {
  with_crew(env => {
    let tasks = Array::makei(12, i => "=== w\{i + 1}\n\nWork.")
    env.planned(tasks.join("\n\n")) |> ignore
    env.ok([
      "stop", "--worker", "5", "--worker", "6", "--worker", "7", "--worker", "8",
    ])
    |> ignore
    @async.with_task_group(group => {
      for name in ["left", "right"] {
        group.spawn_bg(() => {
          env.ok(["start", "--crew", "shop", "--name", name, "--task", "Work"])
          |> ignore
        })
      }
    })
    assert_eq(env.read_opt("block:13.window"), "window:4")
    assert_eq(env.read_opt("block:14.window"), "window:4")
    assert_eq(env.read_opt("window:1.label"), "shop")
    assert_eq(env.read_opt("window:3.label"), "shop 3")
    assert_eq(env.read_opt("window:4.label"), "shop 2")
  })
}

///|
async test "two starts at once share their crew's one tab" {
  with_crew(env => {
    let mut r1 : (Int32, String, String) = (-1, "", "")
    let mut r2 : (Int32, String, String) = (-1, "", "")
    @async.with_task_group(group => {
      let t1 = group.spawn(() => {
        env.run([
          "start", "--crew", "login page", "--name", "left", "--task", "Work left",
          "--file", "a",
        ])
      })
      let t2 = group.spawn(() => {
        env.run([
          "start", "--crew", "login page", "--name", "right", "--task", "Work right",
          "--file", "b",
        ])
      })
      r1 = t1.wait()
      r2 = t2.wait()
    })
    assert_eq((r1.0, r1.2), (0, ""), msg=r1.1)
    assert_eq((r2.0, r2.2), (0, ""), msg=r2.1)
    let b1 = obj_str(parse_obj(r1.1), "block")
    let b2 = obj_str(parse_obj(r2.1), "block")
    assert_not_eq(b1, b2)

    let mut windows = 0
    let mut splits = 0
    for line in env.calls().split("\n") {
      if line.has_prefix("rex window new ") {
        windows += 1
      } else if line.has_prefix("rex split ") {
        splits += 1
      }
    }
    assert_eq(windows, 1)
    assert_eq(splits, 1)
  })
}

///|
async test "stop --all closes panes" {
  with_crew(env => {
    let (c1, _, e1) = env.run([
      "start", "--crew", "login page", "--name", "one", "--task", "Task one",
    ])
    let (c2, _, e2) = env.run([
      "start", "--crew", "login page", "--name", "two", "--task", "Task two",
    ])
    assert_eq((c1, e1), (0, ""))
    assert_eq((c2, e2), (0, ""))
    assert_true(env.block_exists("block:1"))
    assert_true(env.block_exists("block:2"))

    let (code, out, err) = env.run(["stop", "--all"])
    assert_eq((code, err), (0, ""))
    let stopped = obj_arr(parse_obj(out), "stopped")
    assert_eq(stopped, [Json::string("1"), Json::string("2")])
    assert_false(env.block_exists("block:1"))
    assert_false(env.block_exists("block:2"))
    let calls = env.calls()
    assert_true(calls.contains("rex block close block:1"), msg=calls)
    assert_true(calls.contains("rex block close block:2"), msg=calls)

    let before = env.ok(["changes"])
    let again = env.ok(["stop", "--worker", "1"])
    assert_eq(obj_arr(again, "stopped"), [])
    assert_eq(env.calls(), calls)
    assert_eq(env.ok(["changes"]), before)

    let (code, out, err) = env.run(["list"])
    assert_eq((code, err), (0, ""))
    assert_eq(obj_arr(parse_obj(out), "workers"), [])
  })
}

///|
async test "two workers given one --file both start: it is noted, and each is told to share files and commit its own work" {
  with_crew(env => {
    let (c1, out1, e1) = env.run([
      "start", "--crew", "login page", "--name", "first", "--task", "Edit api", "--file",
      "src/api",
    ])
    assert_eq((c1, e1), (0, ""))
    assert_eq(obj_arr(parse_obj(out1), "warnings"), [])

    let (c2, out2, e2) = env.run([
      "start", "--crew", "login page", "--name", "second", "--task", "Edit handler",
      "--file", "src/api",
    ])
    assert_eq((c2, e2), (0, ""))
    let warnings = obj_arr(parse_obj(out2), "warnings")
    assert_eq(warnings.length(), 1)
    let w = warnings[0].stringify()
    assert_true(
      w.contains("`src/api` is also") && w.contains("no fault"),
      msg=w,
    )
    assert_true(w.contains("first"), msg=w)
    let brief = env.opened()[1]
    for
      told in [
        "MAINLY YOURS, no fence: src/api", "Any worker may edit any file its task needs",
        "If the directory is in a git repository, commit your own work", "never delete it",
        "Never push, switch or make a branch, stash, reset, restore, rebase or amend",
        "the hashes of your commits",
      ] {
      assert_true(brief.contains(told), msg="\{told}: \{brief}")
    }
    assert_false(brief.contains("no commit"), msg=brief)

    let (c3, out3, e3) = env.run([
      "start", "--crew", "login page", "--name", "third", "--task", "Edit docs",
      "--file", "docs/notes.md",
    ])
    assert_eq((c3, e3), (0, ""))
    assert_eq(obj_arr(parse_obj(out3), "warnings"), [])
  })
}

///|
async test "no_worker refusal is immediate and tell touches no pane" {
  with_crew(env => {
    let refused = async fn(args : Array[String]) {
      let before = env.calls().length()
      let (code, out, err) = @async.with_timeout(5000, () => env.run(args))
      assert_eq((code, err), (40, ""), msg=out)
      let answer : @core.Answer = @json.from_json(@json.parse(out))
      guard answer is Refused(faults~, ..) && faults.length() == 1 else {
        fail("not one fault: \{out}")
      }
      assert_eq(faults[0].code, NoWorker)
      assert_eq(env.calls()[before:].to_owned(), "", msg=args.join(" "))
    }
    refused(["show", "ghost"])
    refused(["tell", "999", "--text", "hello"])

    env.planned("\{chain}\n\n=== docs\n\nWrite docs.") |> ignore
    env.ok(["done", "docs", "--result", "Written"]) |> ignore
    env.ok(["stop", "--worker", "docs"]) |> ignore
    @fs.write_text(
      "\{env.standin}/block:1.process",
      "{\"last_exit\":{\"exit_code\":1}}",
    )
    assert_eq(states(env.ok(["list"]), "workers"), [
      "db:exited", "api:queued", "ui:queued",
    ])
    // The exited pane still shows a dialog. No key should answer it.
    env.set_screen("block:1", "Trust this folder?\n› 1. Trust and continue\n")
    for name in ["api", "docs", "db"] {
      refused(["tell", name, "--text", "hello"])
    }
    env.ok(["stop", "--worker", "db"]) |> ignore
    refused(["tell", "db", "--text", "hello"])
  })
}

///|
async test "engines answers what has quota, by the groups an engine keeps it in" {
  with_crew(env => {
    @fs.write_text(
      "\{env.standin}/status",
      (
        #|{"accounts":[{"engine":"agy","name":"agy-1","off":false,"windows":[{"name":"g","group":"Gemini","models":["g-high"],"used_percent":2.5,"resets_in":"3h"},{"name":"c","group":"Claude","models":["o-high"],"used_percent":100,"resets_in":"4h"}]},{"engine":"codex","name":"off-1","off":true,"windows":[{"name":"p","group":null,"models":[],"used_percent":1,"resets_in":"1h"}]}]}
      ),
    )
    env.set_picks(
      "agy agy-1\ncodex codex-1\nclaude-code claude-1\nkimi kimi-1\n",
    )
    env.set_limited("codex-1\nclaude-1\n")
    let (code, out, err) = env.run(["engines"])
    assert_eq((code, err), (0, ""), msg=out)
    let rows = obj_arr(parse_obj(out), "engines").map(row => as_obj(row))
    assert_eq(
      rows.map(row => {
        "\{obj_str(row, "engine")} \{obj_str(row, "group")} \{obj_bool(row, "can_start")} \{obj_arr(row, "windows").length()}"
      }),
      [
        "codex  false 0", "agy Gemini true 1", "agy Claude true 1", "claude  false 0",
        "kimi  true 0",
      ],
    )
    // Each group is asked for by a model of its own.
    assert_true(
      env.calls().contains("pick --engine agy --model g-high") &&
      env.calls().contains("pick --engine agy --model o-high"),
      msg=env.calls(),
    )
  })
}
