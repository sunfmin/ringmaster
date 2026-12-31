///|
/// Writes codex's record of the session of the latest run started, whose
/// input is `input`, half of it from the cache.
async fn CrewEnv::record(self : CrewEnv, input : Int32) -> Unit {
  let calls = self.calls()
  guard calls.rev_find("ringmaster run ") is Some(at) &&
    calls[at:].find(": you are") is Some(end) else {
    fail("no prompt opens with its run: \{calls}")
  }
  let opening = calls[at:at + end]
  let dir = "\{self.standin}/.codex/sessions"
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  @fs.write_text(
    "\{dir}/\{input}.jsonl",
    (
      $|{"type":"turn_context","payload":{"model":"gpt-9","effort":"high"}}
      $|{"payload":{"type":"message","content":[{"text":"\{opening}: you are"}]}}
      $|{"payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\{input},"cached_input_tokens":\{input / 2},"output_tokens":7}}}}
    ),
  )
}

///|
async test "after done then ask, list says asking and stats keeps the run done" {
  with_crew(env => {
    env.planned("=== api\n\nBuild.") |> ignore
    let done = env.ok(["done", "api", "--result", "Ready"])
    assert_true(done.get("reported_at") is Some(Number(_, ..)))
    let asked = env.ok(["ask", "api", "--question", "One more?"])
    assert_eq(asked["reported_at"], Json::null())
    assert_false(asked.contains("report_age_seconds"))
    let listed = env.words(["list"])
    assert_true(listed.contains("worker 1 \"api\": asking,"), msg=listed)
    let stats = env.words(["stats", "--crew", "shop"])
    assert_true(stats.contains("worker 1 \"api\": done,"), msg=stats)
    assert_false(stats.contains("awaiting review"), msg=stats)
    let answer = env.ok(["stats", "--crew", "shop"])
    let run = as_obj(obj_arr(answer, "runs")[0])
    assert_eq(obj_str(run, "outcome"), "done")
    assert_false(run.contains("block"))
    assert_false(run.contains("report_age_seconds"))
  })
}

///|
async test "each run keeps its time at work and its tokens, and stats compares them by kind" {
  with_crew(env => {
    env.set_picks("codex codex-1\n")
    let (code, out, _) = env.run([
      "start", "--crew", "login page", "--name", "api", "--kind", "bugfix", "--task",
      "Work",
    ])
    assert_eq(code, 0, msg=out)
    env.record(100)
    // A record that only shows the prompt is another session's.
    @fs.write_text(
      "\{env.standin}/.codex/sessions/0.jsonl",
      "{\"text\":\"I read: ringmaster run 1-\"}",
    )
    // The time it waits for an answer is not its own.
    let (code, out, _) = env.run(["ask", "1", "--question", "Red?"])
    assert_eq(code, 0, msg=out)
    @async.sleep(2500)
    let (code, out, _) = env.run(["tell", "1", "--text", "Red"])
    assert_eq(code, 0, msg=out)
    let (code, out, _) = env.run(["done", "1", "--result", "ok"])
    assert_eq(code, 0, msg=out)
    let (code, out, _) = env.run(["wait", "--timeout", "10"])
    assert_eq(code, 0, msg=out)
    let event = as_obj(obj_arr(parse_obj(out), "events")[0])
    assert_eq(obj_str(event, "block"), "block:1")
    assert_true(event.get("report_age_seconds") is Some(Number(_, ..)))
    let told = as_obj(event["run"])
    assert_eq(obj_str(told, "model"), "gpt-9")
    assert_eq(obj_str(told, "worker"), "1")
    assert_false(told.contains("block"))
    assert_false(told.contains("report_age_seconds"))
    assert_eq(told["run"], Json::number(1))
    assert_eq(obj_str(told, "crew"), "login page")
    assert_eq(obj_str(told, "account"), "codex-1")
    for key in ["queued_at", "started_at", "ended_at"] {
      assert_true(told.get(key) is Some(Number(_, ..)), msg=key)
    }
    let (code, out, _) = env.run(["stats", "--crew", "login page"])
    assert_eq(code, 0, msg=out)
    let answer = parse_obj(out)
    guard as_obj(obj_arr(answer, "runs")[0])
      is {
        "outcome": String(outcome),
        "rounds": Number(rounds, ..),
        "seconds": Number(seconds, ..),
        "input": Number(input, ..),
        "cached": Number(cached, ..),
        "output": Number(output, ..),
        ..
      } else {
      fail(out)
    }
    assert_eq((outcome, rounds, input, cached, output), ("done", 2, 50, 50, 7))
    assert_true(seconds < 2, msg=out)
    let row = as_obj(obj_arr(answer, "compared")[0])
    assert_eq(
      (obj_str(row, "kind"), obj_str(row, "on")),
      ("bugfix", "codex/gpt-9 high"),
    )
    env.ok(["stop", "--worker", "api"]) |> ignore
    let log = env.ok(["log"])
    let closed = as_obj(as_obj(obj_arr(log, "workers")[0])["run"])
    assert_false(closed.contains("block"))
    assert_false(closed.contains("report_age_seconds"))
    assert_eq(Json::object(closed), Json::object(told))
  })
}

///|
/// The same with a PATH of only these stand-ins and engines.
async fn CrewEnv::with_only(
  self : CrewEnv,
  standins : Array[String],
  engines : Array[String],
) -> CrewEnv {
  let bin = "\{self.standin}/bin"
  @fs.mkdir(bin, recursive=true, allow_existing=true)
  for name in standins {
    @fs.symlink(target=@fs.realpath("tests/standins/\{name}"), "\{bin}/\{name}")
  }
  for engine in engines {
    @fs.symlink(target="/usr/bin/true", "\{bin}/\{engine}")
  }
  { ..self, path: "\{bin}:/usr/bin:/bin", }
}

///|
async test "an engine stablehand keeps no account of runs on its own login, one at its limit never" {
  with_crew(env => {
    let env = env.with_only(["rex", "stablehand"], ["codex", "agy", "claude"])
    env.set_picks("agy agy-1\n")
    env.set_limited("agy-1\n")
    let start = engine => {
      env.run([
        "start", "--crew", "login page", "--name", engine, "--task", "Work", "--engine",
        engine,
      ])
    }
    let (code, out, _) = env.run(["engines"])
    assert_eq(code, 0, msg=out)
    assert_eq(
      obj_arr(parse_obj(out), "engines").map(row => {
        obj_bool(as_obj(row), "can_start")
      }),
      [true, false, true, false],
      msg=out,
    )
    let (code, out, _) = start("agy")
    assert_eq(code, 42, msg=out)
    // The refusal says which account was passed over, and why.
    assert_true(out.contains("agy agy-1: a limit holds"), msg=out)
    let (code, out, _) = start("codex")
    assert_eq(code, 0, msg=out)
    let worker = parse_obj(out)
    assert_eq(obj_str(worker, "engine"), "codex")
    assert_eq(worker.get("account"), Some(Json::null()))
    let calls = env.calls()
    assert_true(calls.contains(" -- codex --dangerously"), msg=calls)
    assert_false(calls.contains("stablehand run"), msg=calls)
  })
}

///|
async test "without stablehand the crew runs on the engines' own logins, and passes over one at its limit" {
  with_crew(env => {
    let env = env.with_only(["rex"], ["codex", "claude"])
    let (code, out, _) = env.run([
      "start", "--crew", "login page", "--name", "api", "--task", "Work",
    ])
    assert_eq(code, 0, msg=out)
    assert_eq(obj_str(parse_obj(out), "engine"), "codex")
    assert_true(
      env.calls().contains(" -- codex --dangerously"),
      msg=env.calls(),
    )
    env.set_status("block:1", "idle")
    env.set_screen("block:1", "You've hit your usage limit.\n")
    let (_, out, _) = env.run(["wait", "--timeout", "4"])
    let working = obj_arr(parse_obj(out), "working")
    assert_eq(working.length(), 1, msg=out)
    assert_eq(obj_str(as_obj(working[0]), "engine"), "claude")
    let (code, out, _) = env.run(["engines"])
    assert_eq(code, 0, msg=out)
    assert_eq(
      obj_arr(parse_obj(out), "engines").map(row => {
        obj_bool(as_obj(row), "can_start")
      }),
      [false, false, true, false],
    )
    // The limit is a run of its own, not lost in the one that went on.
    let (_, out, _) = env.run(["stats", "--crew", "login page"])
    assert_eq(
      obj_arr(parse_obj(out), "runs").map(run => obj_str(as_obj(run), "outcome")),
      ["limited", "working"],
      msg=out,
    )
  })
}
