///|
test "news is told in words, its report whole, with who still works" {
  let answer : Json = {
    "events": [
      {
        "worker": "1",
        "name": "api",
        "state": "done",
        "result": "Added /health.\nTested it.",
      },
      {
        "worker": "2",
        "name": "ui",
        "state": "asking",
        "result": "Red or blue?",
      },
    ],
    "working": [{ "worker": "3", "name": "docs" }],
    "timed_out": false,
  }
  assert_eq(
    @crew.say(answer),
    "worker 1 \"api\" is done:\nAdded /health.\nTested it.\n\nworker 2 \"ui\" asks:\nRed or blue?\nanswer it: ringmaster tell 2 --text \"…\"\n\nstill working: worker 3 \"docs\"",
  )
}

///|
test "a refusal is told with its fix" {
  assert_eq(
    @crew.say({
      "error": "x",
      "faults": [
        { "code": "no_worker", "message": "no worker `z`", "fix": "list them" },
      ],
    }),
    "error: no worker `z`\nfix: list them",
  )
}

///|
test "a start names its engine, its tab and each note" {
  assert_eq(
    @crew.say({
      "worker": "4",
      "crew": "login page",
      "tab": "login page",
      "name": "form",
      "engine": "claude",
      "model": "opus",
      "account": "felix",
      "state": "working",
      "result": null,
      "files": [],
      "warnings": ["`a` is also worker 1's"],
    }),
    "worker 4 \"form\": working, on claude opus (account felix), in the tab \"login page\"\nnote: `a` is also worker 1's",
  )
}

///|
test "an engine is told by its quota, a queued task by what it waits for" {
  assert_eq(
    @crew.say({
      "engines": [
        {
          "engine": "agy",
          "group": "Gemini",
          "models": ["g-high"],
          "can_start": true,
          "windows": [
            {
              "account": "a",
              "window": "5h",
              "used_percent": 6.05,
              "resets_in": "3h",
            },
          ],
          "working": 2,
        },
      ],
    }),
    "agy, Gemini: can start (a 5h 6% used, resets in 3h); 2 at work on it\n  models: g-high",
  )
  assert_eq(
    @crew.say({
      "workers": [
        {
          "worker": "2",
          "name": "api",
          "state": "queued",
          "engine": null,
          "engines": ["codex", "claude/opus"],
          "needs": [{ "worker": "1", "name": "db", "state": "working" }],
          "files": ["src"],
        },
      ],
    }),
    "worker 2 \"api\": queued, for codex or claude/opus, files src, after db (working)",
  )
}

///|
test "a log tells each report with what its run took, what was decided and what changed" {
  assert_eq(
    @crew.say({
      "crew": "shop",
      "workers": [
        {
          "worker": "1",
          "name": "api",
          "state": "done",
          "engine": "claude",
          "result": "Built it.",
          "run": {
            "engine": "claude",
            "model": "haiku",
            "effort": "high",
            "seconds": 3720,
            "input": 1000,
            "written": 200,
            "output": 50,
            "cached": 1250000,
          },
        },
        {
          "worker": "2",
          "name": "ui",
          "state": "stopped",
          "engine": "agy",
          "run": { "engine": "agy", "seconds": 59 },
        },
      ],
      "answers": [
        { "worker": "1", "name": "api", "question": "Red?", "answer": "Blue." },
      ],
      "edits": [
        { "worker": "2", "name": "ui", "what": "a new text" },
        { "worker": "2", "name": "ui", "what": "kind  -> tests" },
      ],
    }),
    (
      #|worker 1 "api": done, on claude [1h 2m, 1.3k new tokens, 1.3M cached, claude/haiku high]
      #|Built it.
      #|
      #|worker 2 "ui": stopped, on agy [59s, tokens not known, agy]
      #|
      #|DECIDED FOR THE WORKERS
      #|
      #|worker 1 "api" asked:
      #|Red?
      #|answered:
      #|Blue.
      #|
      #|TASKS CHANGED
      #|worker 2 "ui": a new text
      #|worker 2 "ui": kind  -> tests
    ),
  )
}

///|
test "stats tell each kind's medians, then the crew's runs and their sum" {
  assert_eq(
    @crew.say({
      "compared": [
        {
          "kind": "tests",
          "on": "codex",
          "runs": 3,
          "done": 2,
          "measured": 2,
          "seconds": 65,
          "new_tokens": 950,
          "cached_tokens": 8240,
        },
        {
          "kind": "",
          "on": "agy",
          "runs": 1,
          "done": 1,
          "measured": 0,
          "seconds": 5,
        },
        { "kind": "", "on": "claude", "runs": 1, "done": 0 },
      ],
      "runs": [
        {
          "worker": "1",
          "name": "api",
          "outcome": "done",
          "engine": "codex",
          "seconds": 65,
          "input": 900,
          "written": 0,
          "output": 50,
          "cached": 0,
        },
        {
          "worker": "2",
          "name": "ui",
          "outcome": "exited",
          "engine": "claude",
          "seconds": 10,
        },
      ],
      "crew_seconds": 70,
    }),
    (
      #|MEDIANS OF THE RUNS DONE, the quickest first within a kind
      #|tests: codex: 1m 5s, 950 new tokens, 8.2k cached (2 done of 3)
      #|no kind: agy: 5s, tokens not known (1 done of 1)
      #|no kind: claude: none done (0 done of 1)
      #|
      #|RUNS
      #|worker 1 "api": done, 1m 5s, 950 new tokens, 0 cached, codex
      #|worker 2 "ui": exited, 10s, tokens not known, claude
      #|
      #|the crew took 1m 10s for 1m 15s of work, and 950 new tokens
    ),
  )
}

///|
test "news of a worker that cannot go on says the command to run next" {
  let worker = (id : String, state : String) => {
    let json : Json = {
      "worker": Json::string(id),
      "name": "w",
      "state": Json::string(state),
      "engine": "codex",
      "block": "block:7",
    }
    json
  }
  assert_eq(
    @crew.say({
      "events": [
        worker("1", "blocked"),
        worker("2", "silent"),
        worker("3", "limited"),
        worker("4", "exited"),
      ],
      "engines": [
        {
          "engine": "codex",
          "can_start": false,
          "windows": [{ "account": "a", "window": "5h", "resets_in": "3h" }],
        },
        {
          "engine": "agy",
          "can_start": false,
          "windows": [],
          "why": "not on PATH",
        },
      ],
      "working": [],
      "queued": [
        { "worker": "5", "name": "next", "state": "queued", "needs": [] },
      ],
    }),
    (
      #|worker 1 "w" is blocked by a dialog in its pane.
      #|see it: ringmaster show 1; answer it: rex send-key -b block:7 <key>
      #|
      #|worker 2 "w" stopped without a report, though asked for one.
      #|see why: ringmaster show 2; then: ringmaster tell 2 --text "…"
      #|
      #|worker 3 "w" ran out of quota, on codex, and none of its engines has any.
      #|its edits are kept; choose another: ringmaster retry 3 --engine <ENGINE[/MODEL]>
      #|
      #|worker 4 "w" is gone: its pane or engine ended.
      #|its edits are kept; give its task to a new one: ringmaster retry 4
      #|
      #|WHAT CAN RUN NOW
      #|codex: FULL (a 5h ? used, resets in 3h)
      #|agy: cannot start, not on PATH (quota not known)
      #|
      #|none is working now
      #|Is anything ready to hand out? Start it now, before you do anything yourself. A small fix may be yours if it takes one try; if it needs a second, `ringmaster tell` a worker. Run the full gate after the review, not before.
      #|
      #|queued:
      #|worker 5 "next": queued, can start
    ),
  )
}

///|
test "show tells the task, the last report and the screen; the short answers are a line" {
  assert_eq(
    @crew.say({
      "worker": "1",
      "name": "api",
      "state": "done",
      "engine": "codex",
      "task": "Build it.",
      "result": "Built.",
      "screen": "> _",
    }),
    "worker 1 \"api\": done, on codex\n\nTASK\nBuild it.\n\nLAST REPORT\nBuilt.\n\nSCREEN\n> _",
  )
  let said : Array[(Json, String)] = [
    ({ "stopped": ["1", "2"] }, "stopped 1, 2"),
    ({ "stopped": [] }, "nothing to stop"),
    ({ "workers": [] }, "no tasks"),
    ({ "compared": [] }, "no run has ended yet"),
    (
      { "events": [] },
      "no news\n\nnone is working now\nIs anything ready to hand out? Start it now, before you do anything yourself. A small fix may be yours if it takes one try; if it needs a second, `ringmaster tell` a worker. Run the full gate after the review, not before.",
    ),
    ({ "findings": [] }, "ready: Rex, stablehand and the engines are there"),
    (
      { "findings": [{ "finding": "no rex", "fix": "install it" }] },
      "- no rex\n  fix: install it",
    ),
  ]
  for one in said {
    assert_eq(@crew.say(one.0), one.1)
  }
}

///|
test "workers in one directory are said without it; in two, each with its name, or its path where the names are alike" {
  let worker = (name : String, dir : String) => {
    let json : Json = {
      "worker": "1",
      "name": name,
      "state": "working",
      "dir": dir,
    }
    json
  }
  let listed = (one : String, two : String) => {
    @crew.say({ "workers": [worker("api", one), worker("ui", two)] })
  }
  assert_eq(
    listed("/a/app", "/a/app"),
    "worker 1 \"api\": working\nworker 1 \"ui\": working",
  )
  assert_eq(
    listed("/a/app", "/a/lib"),
    "worker 1 \"api\" in app: working\nworker 1 \"ui\" in lib: working",
  )
  assert_eq(
    listed("/a/app", "/b/app"),
    "worker 1 \"api\" in /a/app: working\nworker 1 \"ui\" in /b/app: working",
  )
  assert_eq(
    @crew.say({
      "events": [],
      "working": [worker("api", "/a/app")],
      "awaiting_review": [worker("ui", "/a/lib")],
      "stop_command": "ringmaster stop --worker 1",
    }),
    "no news\n\nstill working: worker 1 \"api\" in app\n\nTo close after review: worker 1 \"ui\" in lib\nringmaster stop --worker 1",
  )
}

///|
test "what a queued worker waits for is told apart by its place, or by its id where that is one too" {
  let worker = (id : String, name : String, dir : String, needs : Array[Json]) => {
    let json : Json = {
      "worker": id,
      "name": name,
      "state": "queued",
      "dir": dir,
      "needs": Json::array(needs),
    }
    json
  }
  let need = (id : String, dir : String) => {
    let json : Json = {
      "worker": id,
      "name": "api",
      "state": "working",
      "dir": dir,
    }
    json
  }
  // Alone, one line: the place only where it is another.
  assert_eq(
    @crew.say(worker("3", "ui", "/a/lib", [need("1", "/a/lib")])),
    "worker 3 \"ui\": queued, after api (working)",
  )
  assert_eq(
    @crew.say(worker("3", "ui", "/a/lib", [need("1", "/a/app")])),
    "worker 3 \"ui\" in lib: queued, after api in app (working)",
  )
  assert_eq(
    @crew.say({
      "workers": [
        worker("3", "ui", "/a/lib", [need("1", "/a/lib"), need("2", "/a/lib")]),
      ],
    }),
    "worker 3 \"ui\": queued, after api (worker 1, working), api (worker 2, working)",
  )
}
