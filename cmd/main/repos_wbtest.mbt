///|
/// Runs git on `args`, untouched by the config of whoever runs the tests.
async fn git(args : Array[String]) -> Unit {
  let ran = @process.run(
    "git",
    ["-c", "user.name=t", "-c", "user.email=t@example.com", ..args],
    extra_env={ "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1" },
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=_ => true,
  )
  assert_eq(ran.exit_code, 0, msg=ran.stderr_text())
}

///|
/// A new repository `name` of two commits and no remote; answers its
/// directory.
async fn CrewEnv::repository(self : CrewEnv, name : String) -> String {
  let dir = "\{@fs.realpath(self.standin)}/\{name}"
  git(["init", "-q", dir])
  @fs.mkdir("\{dir}/src")
  @fs.write_text("\{dir}/src/name", name)
  git(["-C", dir, "add", "."])
  git(["-C", dir, "commit", "-q", "-m", "Begin \{name}"])
  git(["-C", dir, "commit", "-q", "--allow-empty", "-m", "Go on"])
  dir
}

///|
/// The line that starts `name` of `crew` in `dir`.
fn start_in(dir : String, crew : String, name : String) -> Array[String] {
  ["start", "--crew", crew, "--name", name, "--task", "Work.", "--dir", dir]
}

///|
/// Runs `args`, which must be refused as a usage fault; answers its message
/// and its fix.
async fn CrewEnv::barred(
  self : CrewEnv,
  args : Array[String],
  rex_block~ : String = "block:0",
) -> (String, String) {
  let (code, out, err) = self.run(args, rex_block~)
  assert_eq((code, err), (2, ""), msg="\{args.join(" ")}: \{out}")
  guard obj_arr(parse_obj(out), "faults") is [fault] else {
    fail("not one fault: \{out}")
  }
  let fault = as_obj(fault)
  (obj_str(fault, "message"), obj_str(fault, "fix"))
}

///|
async test "one director works in two repositories at once: list, wait, --after and briefs keep them apart" {
  with_crew(env => {
    let app = env.repository("app")
    let lib = env.repository("lib")
    env.ok(start_in(app, "shop", "api")) |> ignore
    env.ok(start_in(app, "shop", "db")) |> ignore
    assert_eq(
      env.words(["list"]),
      (
        #|worker 1 "api": working, on codex (account codex-1)
        #|worker 2 "db": working, on codex (account codex-1)
      ),
    )
    let one = env.words(["wait", "--timeout", "0"], exit=19)
    assert_true(
      one.contains("still working: worker 1 \"api\", worker 2 \"db\""),
      msg=one,
    )

    env.ok(start_in(lib, "till", "ui")) |> ignore
    let brief = env.opened()[2]
    assert_true(brief.contains("right now: none now"), msg=brief)
    assert_true(brief.contains("no worktree, clone or copy"), msg=brief)
    env.ok([..start_in(lib, "till", "docs"), "--after", "api"]) |> ignore
    env.ok([..start_in(lib, "till", "tests"), "--after", "docs"]) |> ignore
    assert_eq(
      env.words(["list"]),
      (
        #|worker 1 "api" in app: working, on codex (account codex-1)
        #|worker 2 "db" in app: working, on codex (account codex-1)
        #|worker 3 "ui" in lib: working, on codex (account codex-1)
        #|worker 4 "docs" in lib: queued, after api in app (working)
        #|worker 5 "tests" in lib: queued, after docs in lib (queued)
      ),
    )

    // The one `wait` tells of `app`, and starts what waited in `lib`.
    env.ok(["done", "api", "--result", "Built."]) |> ignore
    let told = env.words(["wait"])
    assert_true(
      told.contains("worker 1 \"api\" in app is awaiting review"),
      msg=told,
    )
    assert_true(told.contains("worker 3 \"ui\" in lib"), msg=told)
    assert_true(
      told.contains("To close after review: worker 1 \"api\" in app\n"),
      msg=told,
    )
    let docs = env.listed("docs")
    assert_eq((obj_str(docs, "state"), obj_str(docs, "dir")), ("working", lib))
    let brief = env.opened()[3]
    assert_true(
      brief.contains("DONE BEFORE YOU, by \"api\" in \{app}, its report:"),
      msg=brief,
    )
    // A report from the worker's own directory needs no place.
    env.ok(["done", "docs", "--result", "Written."]) |> ignore
    env.ok(["wait"]) |> ignore
    let brief = env.opened()[4]
    assert_true(
      brief.contains("DONE BEFORE YOU, by \"docs\", its report:"),
      msg=brief,
    )

    // One repository's crew is closed; the other's works on.
    let stopped = env.ok(["stop", "--crew", "shop"])
    assert_eq(obj_arr(stopped, "stopped"), [
      Json::string("1"),
      Json::string("2"),
    ])
    assert_eq(states(env.ok(["list"]), "workers"), [
      "ui:working", "docs:done", "tests:working",
    ])
    assert_true(env.block_exists("block:3"))
    assert_eq(obj_arr(env.ok(["stop", "--crew", "shop"]), "stopped"), [])
  })
}

///|
async test "two repositories whose directories have one name are told apart by their paths" {
  with_crew(env => {
    @fs.mkdir("\{env.standin}/mine")
    @fs.mkdir("\{env.standin}/theirs")
    let mine = env.repository("mine/app")
    let theirs = env.repository("theirs/app")
    env.ok(start_in(mine, "shop", "api")) |> ignore
    env.ok(start_in(theirs, "till", "ui")) |> ignore
    let words = env.words(["list"])
    assert_true(words.contains("\"api\" in \{mine}: "), msg=words)
    assert_true(words.contains("\"ui\" in \{theirs}: "), msg=words)
  })
}

///|
async test "within a repository there is one directory: a worktree, clone, copy or subdirectory is refused, and what git cannot tell from one" {
  with_crew(env => {
    let app = env.repository("app")
    let lib = env.repository("lib")
    let at = name => "\{@fs.realpath(env.standin)}/\{name}"
    git(["-C", app, "worktree", "add", "-q", at("tree")])
    git(["clone", "-q", app, at("clone")])
    git(["clone", "-q", "--depth", "1", "file://\{lib}", at("shallow")])
    git(["init", "-q", at("empty")])
    @fs.mkdir(at("plain"))
    @process.run("cp", ["-R", app, at("copy")]) |> ignore
    // Work of its own leaves a copy a copy.
    git(["-C", at("copy"), "commit", "-q", "--allow-empty", "-m", "Part"])
    git(["-C", app, "commit", "-q", "--allow-empty", "-m", "Ways"])

    env.ok(start_in(app, "shop", "api")) |> ignore
    for name in ["tree", "clone", "copy", "app/src"] {
      // Neither the crew's own title nor another gets round it.
      for crew in ["shop", "till"] {
        let (message, fix) = env.barred(start_in(at(name), crew, "ui"))
        assert_eq(
          message,
          "`\{at(name)}` is in the same repository as `\{app}`, where your worker 1 (api) is: all your workers in one repository edit one directory",
        )
        assert_eq(
          fix,
          "work in `\{app}` (`--dir '\{app}'`), each worker on files of its own; or, once the work in `\{app}` is done, `ringmaster stop --worker 1 --db '\{env.db}'`, then this again",
        )
      }
    }
    @fs.mkdir(at("broken"))
    @fs.write_text(at("broken/.git"), "no gitfile")
    for
      told in [
        (
          "broken",
          "cannot be read by git: fatal: invalid gitfile format: \{at("broken/.git")}",
          "mend that",
        ),
        (
          "plain",
          "is outside git",
          "if it is no copy, `git init '\{at("plain")}'` and commit there",
        ),
        ("empty", "has no commit", "make a first commit in `\{at("empty")}`"),
        (
          "shallow",
          "is a shallow clone, without its first commits",
          "`git -C '\{at("shallow")}' fetch --unshallow`",
        ),
      ] {
      let (name, cause, mend) = told
      let (message, fix) = env.barred(start_in(at(name), "till", "ui"))
      assert_eq(
        message,
        "`\{at(name)}` cannot be told from a copy of `\{app}`, where your worker 1 (api) is, and all your workers in one repository edit one directory: `\{at(name)}` \{cause}",
      )
      assert_true(fix.contains("; or, \{mend}, then this again; or, "), msg=fix)
    }

    // Nor is there a way in beside `start`, or with two repositories.
    env.ok(start_in(lib, "till", "ui")) |> ignore
    let plan = at("plan.txt")
    @fs.write_text(plan, chain)
    let before = env.ok(["db", "export"])
    let (_, fix) = env.barred([
      "plan",
      "--crew",
      "more",
      "--plan-file",
      plan,
      "--dir",
      at("tree"),
    ])
    assert_true(fix.has_prefix("work in `\{app}` (`--dir '\{app}'`)"), msg=fix)
    env.barred(start_in(at("tree"), "more", "db")) |> ignore
    // Refused, nothing of it is written.
    assert_eq(env.ok(["db", "export"]), before)
    env.ok(["stop", "--crew", "shop"]) |> ignore
    env.ok(start_in(at("tree"), "wood", "leaf")) |> ignore
    // `retry` can neither name a directory nor a title.
    assert_eq(
      env.barred(["retry", "api"]).1,
      "once the work in `\{at("tree")}` is done, `ringmaster stop --worker 3 --db '\{env.db}'`, then this again",
    )
    env.ok(["edit", "api", "--task", "Work on."]) |> ignore
    assert_eq(obj_str(env.ok(["show", "api"]), "state"), "stopped")
    env.barred(["retry", "api"]) |> ignore
    env.ok(["stop", "--worker", "leaf"]) |> ignore
    env.ok(["retry", "api"]) |> ignore
  })
}

///|
async test "a directory outside git holds its director as any other does" {
  with_crew(env => {
    let plain = "\{@fs.realpath(env.standin)}/plain"
    @fs.mkdir(plain)
    let app = env.repository("app")
    env.ok(start_in(plain, "shop", "api")) |> ignore
    env.ok(start_in(plain, "till", "db")) |> ignore
    let (message, fix) = env.barred(start_in(app, "till", "ui"))
    assert_true(message.contains("`\{plain}` is outside git"), msg=message)
    assert_true(fix.contains("stop --worker 1 --worker 2 --db "), msg=fix)
  })
}

///|
async test "a crew stays in one directory while it is active" {
  with_crew(env => {
    let app = env.repository("app")
    let lib = env.repository("lib")
    env.ok(start_in(app, "shop", "api")) |> ignore
    let (message, fix) = env.barred(start_in(lib, "shop", "ui"))
    assert_eq(
      message,
      "the crew `shop` is at work in `\{app}` (worker 1, api), and a crew edits one directory: none of it starts in `\{lib}`",
    )
    assert_eq(
      fix,
      "give the crew in `\{lib}` a title of its own; or, once the work in `\{app}` is done, `ringmaster stop --worker 1 --db '\{env.db}'`, then this again",
    )
    // Even beside another crew that is there already.
    env.ok(start_in(lib, "till", "ui")) |> ignore
    env.barred(start_in(lib, "shop", "db")) |> ignore
    env.ok(["stop", "--crew", "shop"]) |> ignore
    env.ok(start_in(lib, "shop", "db")) |> ignore
  })
}

///|
async test "take brings in a crew of another repository, and none that would split one" {
  with_crew(env => {
    let heir = "block:heir"
    let app = env.repository("app")
    let lib = env.repository("lib")
    let clone = "\{@fs.realpath(env.standin)}/clone"
    git(["clone", "-q", app, clone])
    env.ok(start_in(app, "shop", "api")) |> ignore
    let theirs = async fn(args : Array[String]) {
      let (code, out, err) = env.run(args, rex_block=heir)
      assert_eq((code, err), (0, ""), msg=out)
    }
    theirs(start_in(clone, "copied", "db"))
    theirs(start_in(lib, "till", "ui"))
    let (_, fix) = env.barred(["take", "--crew", "copied"])
    assert_true(fix.has_prefix("once the work in `\{app}` is done, "), msg=fix)
    let taken = env.ok(["take", "--crew", "till"])
    assert_eq(states(taken, "workers"), ["api:working", "ui:working"])
    // Refused, it is its director's still.
    let (_, out, _) = env.run(["list"], rex_block=heir)
    assert_eq(states(parse_obj(out), "workers"), ["db:working"])

    // Two crews of one title: no command gives one another.
    theirs(["stop", "--all"])
    theirs(start_in(app, "till", "db"))
    let (message, fix) = env.barred(["take", "--crew", "till"])
    assert_true(message.contains("the crew `till` is at work"), msg=message)
    assert_true(fix.has_prefix("once the work in `\{lib}` is done, "), msg=fix)
  })
}

///|
async test "of starts at once in a repository and its clone, those of one directory get in" {
  with_crew(env => {
    let app = env.repository("app")
    let clone = "\{@fs.realpath(env.standin)}/clone"
    git(["clone", "-q", app, clone])
    // With a worker elsewhere each start runs git, between reading who is
    // there and going in.
    let lib = env.repository("lib")
    env.ok(start_in(lib, "till", "ui")) |> ignore
    let codes = []
    @async.with_task_group(group => {
      for i in 0..<6 {
        let dir = if i % 2 == 0 { app } else { clone }
        group.spawn_bg(() => {
          codes.push(env.run(start_in(dir, "crew \{i}", "w\{i}")).0)
        })
      }
    })
    let dirs = obj_arr(env.ok(["list"]), "workers")
      .map(json => obj_str(as_obj(json), "dir"))
      .filter(dir => dir != lib)
    assert_eq(dirs.length(), 3)
    assert_true(dirs.all(dir => dir == dirs[0]))
    assert_eq(codes.filter(code => code == 2).length(), 3)
  })
}

///|
async test "stop takes workers, a crew or all, and names a crew there is not" {
  with_crew(env => {
    env.ok(["start", "--crew", "shop", "--name", "api", "--task", "Work."])
    |> ignore
    for
      args in [
        ["stop"],
        ["stop", "--crew", "shop", "--all"],
        ["stop", "--crew", "shop", "--worker", "api"],
      ] {
      let (message, _) = env.barred(args)
      assert_true(message.contains("`--crew`"), msg=message)
    }
    let (code, out, _) = env.run(["stop", "--crew", "shop 2"])
    assert_eq(code, 40, msg=out)
    assert_true(out.contains("no crew `shop 2`"), msg=out)
    assert_eq(states(env.ok(["list"]), "workers"), ["api:working"])
  })
}

///|
async test "a name that fits several workers, active or ended in several directories, is refused with the id of each; one active is meant before a newer that ended" {
  with_crew(env => {
    let app = env.repository("app")
    let lib = env.repository("lib")
    env.ok(start_in(app, "shop", "api")) |> ignore
    env.ok(start_in(lib, "till", "api")) |> ignore
    env.ok(start_in(lib, "till", "ui")) |> ignore
    env.ok(["done", "1", "--result", "Built."]) |> ignore
    let plan = "\{env.standin}/plan.txt"
    @fs.write_text(plan, "=== next\nafter: api\n\nGo on.")
    let before = env.ok(["db", "export"])
    let doubted = async fn(args : Array[String]) {
      let (message, fix) = env.barred(args)
      assert_eq(
        message,
        "`api` fits 2 of your workers: 1 (crew `shop`, in \{app}), 2 (crew `till`, in \{lib})",
      )
      assert_eq(
        fix, "give the id of the one you mean, `1` or `2`, for the name",
      )
    }
    for
      args in [
        ["stop", "--worker", "api"],
        ["tell", "api", "--text", "More."],
        ["retry", "api"],
        ["done", "api", "--result", "Ready."],
        ["ask", "api", "--question", "Which?"],
        ["edit", "api", "--kind", "bugfix"],
        ["edit", "ui", "--after", "api"],
        ["wait", "--worker", "api"],
        ["show", "api"],
        [..start_in(lib, "till", "docs"), "--after", "api"],
        ["plan", "--crew", "till", "--dir", lib, "--plan-file", plan],
      ] {
      doubted(args)
    }
    assert_eq(env.ok(["db", "export"]), before)

    // An id is never in doubt, nor a name of which one is left.
    env.ok([..start_in(lib, "till", "docs"), "--after", "2"]) |> ignore
    env.ok(["stop", "--worker", "2"]) |> ignore
    assert_eq(obj_str(env.ok(["show", "api"]), "worker"), "1")
    env.ok(["stop", "--worker", "1"]) |> ignore
    // None active: a wrong guess would land in another directory.
    for
      args in [
        ["show", "api"],
        ["retry", "api"],
        ["edit", "api", "--task", "A"],
      ] {
      doubted(args)
    }
    // Within one directory a name is used again, and its newest is meant.
    env.ok(["stop", "--worker", "ui"]) |> ignore
    env.ok(start_in(lib, "till", "ui")) |> ignore
    env.ok(["stop", "--worker", "ui"]) |> ignore
    assert_eq(obj_str(env.ok(["retry", "ui"]), "worker"), "5")
  })
}

///|
async test "each command a refusal or news prints names the store it was given" {
  with_crew(env => {
    env.ok(["start", "--crew", "shop", "--name", "api", "--task", "Work."])
    |> ignore
    let on = " --db '\{env.db}'"
    env.ok(["ask", "api", "--question", "Which?"]) |> ignore
    let asked = env.words(["wait"])
    assert_true(
      asked.contains("ringmaster tell 1 --text \"…\"\{on}"),
      msg=asked,
    )
    let nobody = env.words(["show", "ghost"], exit=40)
    assert_true(nobody.contains("`ringmaster list --all\{on}`"), msg=nobody)
    let nothing = env.words(["retry", "api"], exit=2)
    assert_true(
      nothing.contains("`ringmaster tell 1 --text \"…\"\{on}`"),
      msg=nothing,
    )
  })
}

///|
async test "a refusal for a worker's state offers only what that state can take" {
  with_crew(env => {
    let app = env.repository("app")
    let on = " --db '\{env.db}'`"
    let offered = async fn(args : Array[String], exit : Int32, fix : String) {
      let words = env.words(args, exit~)
      assert_true(words.contains(fix), msg="\{args.join(" ")}: \{words}")
      assert_eq(words.contains("ringmaster stop"), fix.contains("stop"))
    }
    let more = ["tell", "api", "--text", "More."]
    env.ok(start_in(app, "shop", "api")) |> ignore
    env.ok([..start_in(app, "shop", "ui"), "--after", "api"]) |> ignore
    let edit = "`ringmaster edit 2 --task \"…\"\{on} changes its task before it starts"
    offered(["tell", "ui", "--text", "More."], 40, edit)
    offered(["retry", "ui"], 2, edit)

    let tell = "`ringmaster tell 1 --text \"…\"\{on} gives it more"
    let stop = "\{tell}; or, `ringmaster stop --worker 1\{on}, then this again"
    offered(["retry", "api"], 2, stop)
    offered(["edit", "api", "--no-after"], 2, "\{stop} and `retry`")
    env.ok(["stop", "--worker", "api"]) |> ignore
    let retry = "`ringmaster retry 1\{on} starts its task again"
    offered(more, 40, retry)
    env.ok(["retry", "api"]) |> ignore
    @fs.write_text(
      "\{env.standin}/block:2.process",
      "{\"last_exit\":{\"exit_code\":1}}",
    )
    assert_eq(states(env.ok(["list"]), "workers"), ["api:exited", "ui:queued"])
    offered(more, 40, retry)
    env.ok(["retry", "api"]) |> ignore

    // Its pane closed, one that is done stays so: `stop` opens no way.
    env.ok(["done", "api", "--result", "Built."]) |> ignore
    offered(["retry", "api"], 2, tell)
    offered(["edit", "api", "--no-after"], 2, tell)
    env.ok(["stop", "--worker", "api"]) |> ignore
    let start = "`ringmaster start --crew 'shop' --name 'api' --dir '\{app}' --task \"…\"\{on}"
    offered(more, 40, start)
    offered(["retry", "api"], 2, start)
    offered(["edit", "api", "--task", "A"], 40, start)
  })
}
