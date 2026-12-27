///|
/// db -> api -> ui: each needs the one before.
let chain : String =
  #|=== db
  #|files: src/db
  #|
  #|Build the db.
  #|
  #|=== api
  #|after: db
  #|
  #|Build the api.
  #|
  #|=== ui
  #|after: api
  #|
  #|Build the ui.

///|
/// Runs `plan` on `text` for the crew "shop".
async fn CrewEnv::plan(
  self : CrewEnv,
  text : String,
) -> (Int32, String, String) {
  let file = "\{self.standin}/plan.txt"
  @fs.write_text(file, text)
  self.run(["plan", "--crew", "shop", "--plan-file", file])
}

///|
/// Queues `text`, which must be a good plan; answers its workers.
async fn CrewEnv::planned(
  self : CrewEnv,
  text : String,
) -> Array[Map[String, Json]] {
  let (code, out, err) = self.plan(text)
  assert_eq((code, err), (0, ""), msg=out)
  obj_arr(parse_obj(out), "workers").map(as_obj)
}

///|
/// The worker `name`, including closed reports, for the director in `rex_block`.
async fn CrewEnv::listed(
  self : CrewEnv,
  name : String,
  rex_block~ : String = "block:0",
) -> Map[String, Json] {
  let (code, out, err) = self.run(["list", "--all"], rex_block~)
  assert_eq((code, err), (0, ""), msg=out)
  for json in obj_arr(parse_obj(out), "workers") {
    let worker = as_obj(json)
    if obj_str(worker, "name") == name {
      return worker
    }
  }
  fail("no `\{name}` in \{out}")
}

///|
/// Reports `name` done, as its own pane would, once it is at work: 15 s at
/// most.
async fn CrewEnv::finish(
  self : CrewEnv,
  name : String,
  rex_block~ : String = "block:0",
) -> Unit {
  for _ in 0..<150 {
    let worker = self.listed(name, rex_block~)
    if obj_str(worker, "state") == "working" {
      let (code, out, err) = self.run(
        ["done", obj_str(worker, "worker"), "--result", "report of \{name}"],
        rex_block=obj_str(worker, "block"),
      )
      assert_eq((code, err), (0, ""), msg=out)
      return
    }
    @async.sleep(100)
  }
  fail("`\{name}` never started")
}

///|
/// One `wait --all` while each of `names` in turn starts and reports done;
/// answers what the wait answered.
async fn CrewEnv::relay(
  self : CrewEnv,
  names : Array[String],
  rex_block~ : String = "block:0",
) -> Map[String, Json] {
  let mut waited : (Int32, String, String) = (-1, "", "")
  @async.with_task_group(group => {
    let waiter = group.spawn(() => {
      self.run(["wait", "--all", "--timeout", "15"], rex_block~)
    })
    for name in names {
      self.finish(name, rex_block~)
    }
    waited = waiter.wait()
  })
  let (code, out, err) = waited
  assert_eq((code, err), (0, ""), msg=out)
  let answer = parse_obj(out)
  assert_eq(obj_bool(answer, "timed_out"), false)
  assert_eq(obj_arr(answer, "working"), [])
  answer
}

///|
/// Each worker's `name:state`, in the order `key` of `answer` holds them.
fn states(answer : Map[String, Json], key : String) -> Array[String] raise {
  obj_arr(answer, key).map(json => {
    let worker = as_obj(json)
    "\{obj_str(worker, "name")}:\{obj_str(worker, "state")}"
  })
}

///|
/// The calls that opened a pane, one line each.
async fn CrewEnv::opened(self : CrewEnv) -> Array[String] {
  self
  .calls()
  .split("\n")
  .filter(line => {
    line.has_prefix("rex window new ") || line.has_prefix("rex split ")
  })
  .map(line => line.to_owned())
  .collect()
}

///|
async test "a chain relays itself under one wait, each told the report before it" {
  with_crew(env => {
    let workers = env.planned(chain)
    assert_eq(workers.map(w => obj_str(w, "state")), [
      "working", "queued", "queued",
    ])
    assert_eq(workers.map(w => obj_str(w, "block")), ["block:1", "", ""])
    assert_eq(obj_arr(workers[1], "waits_for"), [Json::string("db (working)")])

    let answer = env.relay(["db", "api", "ui"])
    assert_eq(states(answer, "events"), ["db:done", "api:done", "ui:done"])
    assert_eq(obj_arr(answer, "queued"), [])

    let opened = env.opened()
    assert_eq(opened.length(), 3)
    assert_true(opened[0].contains("Build the db."), msg=opened[0])
    assert_true(opened[1].contains("Build the api."), msg=opened[1])
    assert_true(opened[1].contains("report of db"), msg=opened[1])
    assert_true(opened[2].contains("Build the ui."), msg=opened[2])
    assert_true(opened[2].contains("report of api"), msg=opened[2])
  })
}

///|
async test "independent tasks start at once, each on an engine it names, and only the dependent one waits" {
  with_crew(env => {
    // Codex has none: `left` runs on the next engine it names, not on the
    // first with quota.
    env.set_picks("codex codex-1\nagy agy-1\nclaude-code claude-1\n")
    env.set_limited("codex-1\n")
    let workers = env.planned(
      (
        #|=== left
        #|engine: codex, claude/opus
        #|
        #|Go left.
        #|
        #|=== right
        #|
        #|Go right.
        #|
        #|=== both
        #|after: left, right
        #|
        #|Join them.
      ),
    )
    assert_eq(workers.map(w => obj_str(w, "state")), [
      "working", "working", "queued",
    ])
    assert_eq(obj_arr(workers[2], "waits_for"), [
      Json::string("left (working)"),
      Json::string("right (working)"),
    ])

    assert_eq(obj_str(workers[0], "engine"), "claude")
    assert_eq(obj_str(workers[1], "engine"), "agy")
    let calls = env.calls()
    assert_true(
      calls.contains(
        "stablehand run --account claude-1 -- claude --dangerously-skip-permissions --model opus",
      ),
      msg=calls,
    )

    // One of two done is not enough.
    env.finish("left")
    let (code, out, err) = env.run(["wait"])
    assert_eq((code, err), (0, ""), msg=out)
    let answer = parse_obj(out)
    assert_eq(states(answer, "events"), ["left:done"])
    assert_eq(states(answer, "queued"), ["both:queued"])
    assert_eq(env.opened().length(), 2)

    let answer = env.relay(["right", "both"])
    assert_eq(states(answer, "events"), ["right:done", "both:done"])
    let opened = env.opened()
    assert_true(opened[2].contains("report of left"), msg=opened[2])
    assert_true(opened[2].contains("report of right"), msg=opened[2])
  })
}

///|
async test "a bad plan is refused with every fault and queues nothing" {
  with_crew(env => {
    let (code, out, err) = env.plan(
      (
        #|=== good
        #|
        #|Fine by itself.
        #|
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
        #|Never starts.
        #|
        #|=== hen
        #|after: egg
        #|
        #|Lay.
        #|
        #|=== egg
        #|after: hen
        #|
        #|Hatch.
        #|
        #|=== hollow
      ),
    )
    assert_eq((code, err), (2, ""), msg=out)
    let answer : @core.Answer = @json.from_json(@json.parse(out))
    guard answer is Refused(faults~, ..) else { fail("not refused: \{out}") }
    for fault in faults {
      assert_eq(fault.code, Usage)
    }
    for name in ["twin", "nowhere", "hen", "egg", "hollow"] {
      assert_true(out.contains(name), msg="`\{name}` in \{out}")
    }
    let (code, out, err) = env.run(["list"])
    assert_eq((code, err), (0, ""), msg=out)
    assert_eq(obj_arr(parse_obj(out), "workers"), [])
    assert_eq(env.opened(), [])
  })
}

///|
async test "a needed task that exits ends the wait, and its retry lets the rest start" {
  with_crew(env => {
    env.planned(chain) |> ignore
    @fs.write_text(
      "\{env.standin}/block:1.process",
      "{\"last_exit\":{\"exit_code\":1}}",
    )
    let answer = env.relay([])
    assert_eq(states(answer, "events"), ["db:exited"])
    assert_eq(states(answer, "queued"), ["api:queued", "ui:queued"])
    let api = as_obj(obj_arr(answer, "queued")[0])
    assert_eq(obj_arr(api, "waits_for"), [Json::string("db (exited)")])

    let (code, out, err) = env.run(["retry", "db"])
    assert_eq((code, err), (0, ""), msg=out)
    assert_eq(obj_str(parse_obj(out), "worker"), "1")
    assert_false(env.block_exists("block:1"))
    let answer = env.relay(["db", "api", "ui"])
    assert_eq(states(answer, "events"), ["db:done", "api:done", "ui:done"])

    // One that reported is not tried again.
    let (code, out, _) = env.run(["retry", "db"])
    assert_eq(code, 2, msg=out)
  })
}

///|
async test "stop on a done worker closes its pane and what needs it still starts" {
  with_crew(env => {
    env.planned(chain) |> ignore
    env.finish("db")
    let (code, out, err) = env.run(["stop", "--worker", "db"])
    assert_eq((code, err), (0, ""), msg=out)
    assert_false(env.block_exists("block:1"))
    assert_eq(obj_str(env.listed("db"), "state"), "done")
    // A queued one is stopped for good.
    let (code, out, err) = env.run(["stop", "--worker", "ui"])
    assert_eq((code, err), (0, ""), msg=out)

    env.relay(["api"]) |> ignore
    let opened = env.opened()
    assert_eq(opened.length(), 2)
    assert_true(opened[1].contains("report of db"), msg=opened[1])
  })
}

///|
async test "log keeps what a worker asked and was told, after it is stopped too" {
  with_crew(env => {
    let (code, out, err) = env.run([
      "start", "--crew", "shop", "--name", "api", "--task", "Build the api.",
    ])
    assert_eq((code, err), (0, ""), msg=out)
    for
      args in [
        ["ask", "api", "--question", "JSON or YAML?"],
        ["tell", "api", "--text", "Use JSON."],
        // Told while at work: no answer to a question.
        ["tell", "api", "--text", "Hurry."],
        ["stop", "--worker", "api"],
      ] {
      let (code, out, err) = env.run(args)
      assert_eq((code, err), (0, ""), msg=out)
    }
    let (code, out, err) = env.run(["log"])
    assert_eq((code, err), (0, ""), msg=out)
    let log = parse_obj(out)
    assert_eq(obj_str(log, "crew"), "shop")
    assert_eq(states(log, "workers"), ["api:stopped"])
    let expected : Json = [
      {
        "worker": "1",
        "name": "api",
        "question": "JSON or YAML?",
        "answer": "Use JSON.",
      },
    ]
    assert_eq(Json::array(obj_arr(log, "answers")), expected)
  })
}

///|
async test "take gives another pane the crew, and its wait goes on with it" {
  with_crew(env => {
    env.planned(chain) |> ignore
    let heir = "block:90"
    let (code, out, _) = env.run(["take", "--crew", "nobody's"], rex_block=heir)
    assert_eq(code, 40, msg=out)
    let (code, out, err) = env.run(["take", "--crew", "shop"], rex_block=heir)
    assert_eq((code, err), (0, ""), msg=out)
    assert_eq(states(parse_obj(out), "workers"), [
      "db:working", "api:queued", "ui:queued",
    ])
    let (code, out, err) = env.run(["list"])
    assert_eq((code, err), (0, ""), msg=out)
    assert_eq(obj_arr(parse_obj(out), "workers"), [])

    let answer = env.relay(["db", "api", "ui"], rex_block=heir)
    assert_eq(states(answer, "events"), ["db:done", "api:done", "ui:done"])
    assert_true(env.block_exists(heir))
    let (code, out, err) = env.run(["stop", "--worker", "db"], rex_block=heir)
    assert_eq((code, err), (0, ""), msg=out)
    let taken = env.ok(["take", "--crew", "shop"])
    assert_eq(states(taken, "workers"), ["api:done", "ui:done"])
    assert_eq(taken["closed"], Json::number(1))
    assert_eq(obj_arr(taken, "closed_names"), [Json::string("db")])
  })
}

///|
async test "no quota with nothing at work is exit 42, and the task stays queued" {
  with_crew(env => {
    env.planned(chain) |> ignore
    env.finish("db")
    env.set_picks("codex codex-1\n")
    env.set_limited("codex-1\n")
    // The report not told yet comes first; a refusal would hide it.
    let answer = env.relay([])
    assert_eq(states(answer, "events"), ["db:done"])
    assert_true(answer.contains("stop_command"))
    assert_eq(states(answer, "queued"), ["api:queued", "ui:queued"])
    let (code, out, err) = env.run(["wait", "--all", "--timeout", "15"])
    assert_eq((code, err), (42, ""), msg=out)
    let answer : @core.Answer = @json.from_json(@json.parse(out))
    guard answer is Refused(faults~, ..) && faults.length() == 1 else {
      fail("not one fault: \{out}")
    }
    assert_eq(faults[0].code, NoEngine)
    assert_eq(obj_str(env.listed("api"), "state"), "queued")
    let refusal = env.words(["wait"], exit=42)
    assert_false(refusal.contains("ringmaster stop"), msg=refusal)
    let help = env.words(["wait", "--help"])
    assert_true(help.contains("A refusal has no reminder"), msg=help)

    // Quota back, the same wait goes on.
    env.set_picks("agy agy-1\n")
    env.relay(["api", "ui"]) |> ignore
  })
}

///|
async test "a dialog drawn after its engine says blocked is answered, not told" {
  with_crew(env => {
    let (code, out, err) = env.run([
      "start", "--crew", "login page", "--name", "late", "--task", "Work",
    ])
    assert_eq((code, err), (0, ""), msg=out)
    env.set_status("block:1", "blocked")
    let mut waited = (-1, "", "")
    @async.with_task_group(group => {
      let waiter = group.spawn(() => env.run(["wait", "--timeout", "12"]))
      @async.sleep(1500)
      env.set_screen(
        "block:1", "Do you trust the contents of this project?\n> Yes, I trust this folder\n  No, exit\n",
      )
      for _ in 0..<100 {
        if env.keys("block:1").contains("enter") {
          break
        }
        @async.sleep(50)
      }
      env.set_status("block:1", "working")
      env.run(["done", "1", "--result", "ok"]) |> ignore
      waited = waiter.wait()
    })
    let (code, out, _) = waited
    assert_eq(code, 0, msg=out)
    let events = obj_arr(parse_obj(out), "events")
    assert_eq(events.length(), 1)
    assert_eq(obj_str(as_obj(events[0]), "state"), "done")
  })
}

///|
async test "at a limit the task goes to the next engine it names, and `start --after` waits for it" {
  with_crew(env => {
    env.set_picks("codex codex-1\nagy agy-1\nclaude-code claude-1\n")
    let (code, out, err) = env.run([
      "start", "--crew", "login page", "--name", "api", "--task", "Work", "--engine",
      "codex", "--engine", "claude/opus",
    ])
    assert_eq((code, err), (0, ""), msg=out)
    let (code, out, _) = env.run([
      "start", "--crew", "login page", "--name", "ui", "--task", "Draw", "--after",
      "api",
    ])
    assert_eq(code, 0, msg=out)
    assert_eq(obj_str(parse_obj(out), "state"), "queued")
    env.set_status("block:1", "idle")
    env.set_screen("block:1", "You've hit your usage limit.\n")
    let (_, out, _) = env.run(["wait", "--timeout", "4"])
    let working = obj_arr(parse_obj(out), "working")
    assert_eq(working.length(), 1, msg=out)
    let api = as_obj(working[0])
    assert_eq(
      (obj_str(api, "engine"), obj_str(api, "model")),
      ("claude", "opus"),
    )
    assert_eq(obj_arr(parse_obj(out), "queued").length(), 1)
  })
}

///|
async test "a director's workers share one directory: another is refused while one has a task or a pane" {
  with_crew(env => {
    let other = @fs.realpath(env.standin)
    let start = (name : String, crew : String, dir : String) => {
      [
        "start", "--crew", crew, "--name", name, "--task", "Build it.", "--dir",
        dir,
      ]
    }
    let accepted = async fn(args : Array[String]) {
      let (code, out, err) = env.run(args)
      assert_eq((code, err), (0, ""), msg=out)
    }
    let refused = async fn(args : Array[String]) {
      let (code, out, _) = env.run(args)
      assert_eq(code, 2, msg=out)
      assert_true(out.contains("one directory"), msg=out)
    }
    accepted(start("api", "shop", "."))
    let brief = env.opened()[0]
    assert_true(brief.contains("no worktree, clone or copy"), msg=brief)

    // Neither another crew's title nor a plan gets round it.
    let plan = "\{env.standin}/plan.txt"
    @fs.write_text(plan, chain)
    let planned = [
      "plan", "--crew", "shop", "--plan-file", plan, "--dir", other,
    ]
    refused(start("ui", "shop", other))
    refused(start("ui", "till", other))
    refused(planned)
    let (_, out, _) = env.run(["list"])
    assert_eq(states(parse_obj(out), "workers"), ["api:working"])

    // Done, its pane can still be told more; stopped, it holds nothing.
    env.finish("api")
    refused(planned)
    accepted(["stop", "--worker", "api"])
    accepted(start("ui", "shop", other))
    accepted(["stop", "--worker", "ui"])
    accepted(start("db", "shop", "."))
    refused(["retry", "ui"])
    accepted(["stop", "--worker", "db"])
    accepted(["retry", "ui"])
  })
}

///|
async test "a retry runs on the engines the task named, or on those it names itself" {
  with_crew(env => {
    let ran_on = async fn(args : Array[String]) {
      let worker = env.ok(args)
      env.ok(["stop", "--worker", "api"]) |> ignore
      (obj_str(worker, "engine"), worker.get("model"))
    }
    let opus = ("claude", Some(Json::string("opus")))
    assert_eq(
      ran_on([
        "start", "--crew", "shop", "--name", "api", "--task", "Work", "--engine",
        "claude/opus",
      ]),
      opus,
    )
    assert_eq(ran_on(["retry", "api"]), opus)
    assert_eq(ran_on(["retry", "api", "--engine", "agy"]).0, "agy")
  })
}
