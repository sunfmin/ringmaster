///|
/// The directory the call that opened a pane names as its worker's roles.
fn roles_dir(opened : String) -> String raise {
  guard opened.find("rolesmith doctor --project '") is Some(at) else {
    fail("no roles in \{opened}")
  }
  let rest = opened[at + "rolesmith doctor --project '".length():]
  guard rest.find("'") is Some(end) else { fail(opened) }
  rest[:end].to_owned()
}

///|
async test "a worker started with roles is told to read each, and those they require, from files of its own" {
  with_crew(env => {
    let started = env.ok([
      "start", "--crew", "shop", "--name", "api", "--task", "Build", "--role", "felix/coder",
      "--role", "screen-designer",
    ])
    assert_eq(obj_arr(started, "roles"), [
      Json::string("felix/coder"),
      Json::string("screen-designer"),
    ])
    assert_true(
      env.words(["list"]).contains(", as felix/coder and screen-designer"),
    )
    let opened = env.opened()[0]
    let dir = roles_dir(opened)
    for role in ["coder", "screen-designer", "repo-hand"] {
      let core = "\{dir}/.agents/skills/rolesmith-\{role}/SKILL.md"
      assert_true(opened.contains(core), msg=opened)
      assert_true(@fs.exists(core), msg=core)
    }
    // One with none is told of none.
    env.ok(["start", "--crew", "shop", "--name", "ui", "--task", "Draw"])
    |> ignore
    assert_false(env.opened()[1].contains("rolesmith"))
  })
}

///|
async test "a role no source has is refused before anything is queued, each named" {
  with_crew(env => {
    let start = ["start", "--crew", "shop", "--name", "api", "--task", "Build"]
    let (code, out, _) = env.run([..start, "--role", "baker", "--role", "poet"])
    assert_eq(code, 43, msg=out)
    for role in ["baker", "poet"] {
      assert_true(out.contains("no source has a role \{role}"), msg=out)
    }
    let (code, out, _) = env.plan(
      "=== db\nrole: coder\n\nBuild.\n\n=== api\nrole: baker\n\nBuild.",
    )
    assert_eq(code, 43, msg=out)
    assert_eq(obj_arr(env.ok(["list"]), "workers"), [])
    assert_eq(env.opened(), [])
  })
}

///|
async test "a retried worker keeps the rev of its roles, and an edit gives it others" {
  with_crew(env => {
    let workers = env.planned("=== api\nrole: felix/coder\n\nBuild.")
    assert_eq(obj_arr(workers[0], "roles"), [Json::string("felix/coder")])
    let first = roles_dir(env.opened()[0])
    @fs.write_text("\{env.standin}/rev", "rev-2")
    env.ok(["stop", "--worker", "api"]) |> ignore
    env.ok(["retry", "api"]) |> ignore
    assert_eq(roles_dir(env.opened()[1]), first)
    assert_true(
      @fs.read_text("\{first}/rolesmith.toml").contains("coder rev-1"),
    )
    env.ok(["stop", "--worker", "api"]) |> ignore
    env.ok(["edit", "api", "--role", "screen-designer", "--role", "repo-hand"])
    |> ignore
    // Another edit leaves them.
    let edited = env.ok(["edit", "api", "--kind", "bugfix"])
    assert_eq(obj_arr(edited, "roles"), [
      Json::string("screen-designer"),
      Json::string("repo-hand"),
    ])
    env.ok(["retry", "api"]) |> ignore
    let opened = env.opened()[2]
    assert_true(opened.contains("rolesmith-screen-designer/SKILL.md"))
    assert_false(opened.contains("rolesmith-coder/SKILL.md"), msg=opened)
    let log = env.words(["log"])
    assert_true(
      log.contains("role felix/coder -> screen-designer, repo-hand"),
      msg=log,
    )
  })
}

///|
async test "without rolesmith doctor names it, and a start with a role is refused with its install" {
  with_crew(env => {
    let missing = "`rolesmith` is not on PATH"
    assert_false(env.words(["doctor"]).contains(missing))
    let env = env.with_only(["rex", "stablehand"], ["codex", "agy", "claude"])
    assert_true(env.words(["doctor"]).contains(missing))
    let (code, out, _) = env.run([
      "start", "--crew", "shop", "--name", "api", "--task", "Build", "--role", "coder",
    ])
    assert_eq(code, 43, msg=out)
    assert_true(out.contains("brew install sunfmin/tap/rolesmith"), msg=out)
  })
}
