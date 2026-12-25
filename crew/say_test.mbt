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
test "a start names its engine, its tab and each warning" {
  assert_eq(
    @crew.say({
      "worker": "4",
      "crew": "login page",
      "name": "form",
      "engine": "claude",
      "model": "opus",
      "account": "felix",
      "state": "working",
      "result": null,
      "files": [],
      "warnings": ["`a` is also worker 1's"],
    }),
    "worker 4 \"form\": working, on claude opus (account felix), in the tab \"login page\"\nwarning: `a` is also worker 1's",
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
          "waits_for": ["db (working)"],
          "files": ["src"],
        },
      ],
    }),
    "worker 2 \"api\": queued, for codex or claude/opus, files src, after db (working)",
  )
}
