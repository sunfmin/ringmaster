///|
/// Runs `args`, which must pass; answers the object they answer.
async fn CrewEnv::ok(self : CrewEnv, args : Array[String]) -> Map[String, Json] {
  let (code, out, err) = self.run(args)
  assert_eq((code, err), (0, ""), msg=out)
  parse_obj(out)
}

///|
async test "a queued task is edited under its own id, and starts as it then stands" {
  with_crew(env => {
    let workers = env.planned(chain)
    let api = obj_str(workers[1], "worker")
    let edited = env.ok([
      "edit", "api", "--task", "Build it in Rust.", "--file", "src/api", "--engine",
      "claude/opus", "--kind", "feature",
    ])
    assert_eq(
      (obj_str(edited, "worker"), obj_str(edited, "state")),
      (api, "queued"),
    )
    assert_eq(obj_arr(edited, "waits_for"), [Json::string("db (working)")])
    // What comes after it still does.
    let answer = env.relay(["db", "api", "ui"])
    assert_eq(states(answer, "events"), ["db:done", "api:done", "ui:done"])
    let opened = env.opened()
    assert_true(opened[1].contains("Build it in Rust."), msg=opened[1])
    assert_false(opened[1].contains("Build the api."), msg=opened[1])
    assert_true(opened[1].contains("YOUR FILES: src/api"), msg=opened[1])
    assert_true(opened[1].contains("--model opus"), msg=opened[1])
    let edits = obj_arr(env.ok(["log"]), "edits")
    assert_eq(edits.length(), 1)
    assert_eq(obj_str(as_obj(edits[0]), "task_before"), "Build the api.")
  })
}

///|
async test "what a task waits for is edited: a circle changes nothing, and with nothing left it starts" {
  with_crew(env => {
    env.planned(chain) |> ignore
    let (code, out, _) = env.run([
      "edit", "api", "--after", "ui", "--task", "Lost",
    ])
    assert_eq(code, 2, msg=out)
    assert_true(out.contains("wait for each other"), msg=out)
    let api = env.ok(["show", "api"])
    assert_eq(obj_str(api, "task"), "Build the api.")
    let (code, out, _) = env.run(["edit", "api", "--after", "api"])
    assert_eq(code, 2, msg=out)
    // One at work waits for none.
    let (code, out, _) = env.run(["edit", "db", "--after", "ui"])
    assert_eq(code, 2, msg=out)
    let (code, out, _) = env.run(["edit", "api"])
    assert_eq(code, 2, msg=out)
    // A new task between two.
    env.ok(["edit", "ui", "--after", "db"]) |> ignore
    let started = env.ok(["edit", "api", "--no-after"])
    assert_eq(obj_str(started, "state"), "working")
    assert_eq(env.opened().length(), 2)
  })
}

///|
async test "a worker at work is told its new task, and one that takes it over gets that and what was told" {
  with_crew(env => {
    env.ok(["start", "--crew", "login", "--name", "api", "--task", "Old words"])
    |> ignore
    env.ok(["edit", "api", "--task", "New words"]) |> ignore
    env.ok(["ask", "1", "--question", "Red?"]) |> ignore
    env.ok(["tell", "api", "--text", "Blue"]) |> ignore
    // Its kind alone is not its worker's business.
    env.ok(["edit", "api", "--kind", "bugfix"]) |> ignore
    let sent = env.calls()
    assert_true(sent.contains("New words"), msg=sent)
    env.ok(["stop", "--worker", "api"]) |> ignore
    env.ok(["edit", "api", "--file", "src"]) |> ignore
    assert_eq(env.opened().length(), 1)
    env.ok(["retry", "api"]) |> ignore
    let opened = env.opened()[1]
    assert_true(opened.contains("New words"), msg=opened)
    assert_true(
      opened.contains("ASKED OF THE DIRECTOR: Red?\\nITS ANSWER: Blue"),
      msg=opened,
    )
    assert_true(opened.contains("YOUR FILES: src"), msg=opened)
    assert_false(opened.contains("Old words"), msg=opened)
  })
}

///|
async test "a new text for a worker at a dialog closes its pane, and its retry has the text" {
  with_crew(env => {
    env.ok(["start", "--crew", "login", "--name", "api", "--task", "Old words"])
    |> ignore
    env.set_status("block:1", "blocked")
    env.set_screen("block:1", "Pick a colour\n")
    let answer = env.ok(["wait", "--timeout", "12"])
    assert_eq(states(answer, "events"), ["api:blocked"])
    let edited = env.ok(["edit", "api", "--task", "New words"])
    assert_eq(obj_str(edited, "state"), "stopped")
    assert_true(env.calls().contains("rex block close block:1"))
    env.ok(["retry", "api"]) |> ignore
    assert_true(env.opened()[1].contains("New words"))
  })
}
