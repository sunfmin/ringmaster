///|
test "Engine::parse, name, and account_kind" {
  assert_eq(@crew.Engine::parse("codex"), Some(Codex))
  assert_eq(@crew.Engine::parse("agy"), Some(Agy))
  assert_eq(@crew.Engine::parse("claude"), Some(Claude))
  assert_eq(@crew.Engine::parse("claude-code"), Some(Claude))
  assert_eq(@crew.Engine::parse("kimi"), Some(Kimi))
  assert_eq(@crew.Engine::parse("other"), None)
  assert_eq(@crew.Engine::parse(""), None)

  assert_eq(@crew.Engine::Codex.name(), "codex")
  assert_eq(@crew.Engine::Agy.name(), "agy")
  assert_eq(@crew.Engine::Claude.name(), "claude")
  assert_eq(@crew.Engine::Kimi.name(), "kimi")

  assert_eq(@crew.Engine::Codex.account_kind(), "codex")
  assert_eq(@crew.Engine::Agy.account_kind(), "agy")
  assert_eq(@crew.Engine::Claude.account_kind(), "claude-code")
  assert_eq(@crew.Engine::Kimi.account_kind(), "kimi")
}

///|
test "Engine::argv builds interactive commands with and without model" {
  assert_eq(
    @crew.Engine::Codex.argv(model=None, prompt="fix bug"),
    (["codex", "--dangerously-bypass-approvals-and-sandbox", "fix bug"], None),
  )
  assert_eq(
    @crew.Engine::Codex.argv(model=Some("o3"), prompt="fix bug"),
    (
      [
        "codex", "--dangerously-bypass-approvals-and-sandbox", "-m", "o3", "fix bug",
      ],
      None,
    ),
  )
  assert_eq(
    @crew.Engine::Agy.argv(model=None, prompt="fix bug"),
    (["agy", "--dangerously-skip-permissions", "-i", "fix bug"], None),
  )
  assert_eq(
    @crew.Engine::Agy.argv(model=Some("gemini-3"), prompt="fix bug"),
    (
      [
        "agy", "--dangerously-skip-permissions", "--model", "gemini-3", "-i", "fix bug",
      ],
      None,
    ),
  )
  assert_eq(
    @crew.Engine::Claude.argv(model=None, prompt="fix bug"),
    (["claude", "--dangerously-skip-permissions", "fix bug"], None),
  )
  assert_eq(
    @crew.Engine::Claude.argv(model=Some("opus"), prompt="fix bug"),
    (
      ["claude", "--dangerously-skip-permissions", "--model", "opus", "fix bug"],
      None,
    ),
  )
  // kimi takes no prompt on its command line but one it answers and ends.
  assert_eq(
    @crew.Engine::Kimi.argv(model=None, prompt="fix bug"),
    (["kimi", "--auto"], Some("fix bug")),
  )
  assert_eq(
    @crew.Engine::Kimi.argv(model=Some("fake/m"), prompt="fix bug"),
    (["kimi", "--auto", "--model", "fake/m"], Some("fix bug")),
  )
}

///|
test "status extracts main record state or falls back to first" {
  let single = @json.parse(
    "{\"records\":[{\"state\":\"working\",\"app\":\"codex\"}]}",
  )
  assert_eq(@crew.status(single), Some("working"))

  let empty_id = @json.parse(
    "{\"records\":[{\"id\":\"sub\",\"state\":\"working\"},{\"id\":\"\",\"state\":\"done\"}]}",
  )
  assert_eq(@crew.status(empty_id), Some("done"))

  let no_id_second = @json.parse(
    "{\"records\":[{\"id\":\"sub\",\"state\":\"working\"},{\"state\":\"idle\"}]}",
  )
  assert_eq(@crew.status(no_id_second), Some("idle"))

  let null_id = @json.parse(
    "{\"records\":[{\"id\":\"sub\",\"state\":\"working\"},{\"id\":null,\"state\":\"blocked\"}]}",
  )
  assert_eq(@crew.status(null_id), Some("blocked"))

  let all_have_id = @json.parse(
    "{\"records\":[{\"id\":\"a\",\"state\":\"error\"},{\"id\":\"b\",\"state\":\"working\"}]}",
  )
  assert_eq(@crew.status(all_have_id), Some("error"))

  assert_eq(@crew.status(@json.parse("{\"records\":[]}")), None)
  assert_eq(@crew.status(@json.parse("{}")), None)
  assert_eq(@crew.status(@json.parse("null")), None)
}

///|
test "pasted wraps in bracketed paste and strips embedded ESC" {
  assert_eq(@crew.pasted("hello\nworld"), "\u{1b}[200~hello\nworld\u{1b}[201~")
  assert_eq(
    @crew.pasted("a\u{1b}[201~b\u{1b}c"),
    "\u{1b}[200~a[201~bc\u{1b}[201~",
  )
  assert_eq(@crew.pasted(""), "\u{1b}[200~\u{1b}[201~")
}

///|
test "dialog detects agy trust screen" {
  let screen =
    #|Accessing workspace:
    #|
    #|/private/tmp/x
    #|
    #|Do you trust the contents of this project?
    #|
    #|Antigravity CLI requires permission to read, edit, and execute files here.
    #|
    #|> Yes, I trust this folder
    #|  No, exit
    #|
    #|  ↑/↓ Navigate · enter Confirm
  assert_eq(@crew.dialog(screen), Some({ name: "trust", keys: ["enter"], }))
}

///|
test "dialog detects codex trust screen" {
  let screen =
    #|  Trust this folder? Codex can read, edit, and run files here, subject to your
    #|  permission settings.
    #|› 1. Trust and continue
    #|  2. Back to Agent Command Center
    #|
    #|  enter continue · esc back · ⌃c quit
  assert_eq(@crew.dialog(screen), Some({ name: "trust", keys: ["enter"], }))
}

///|
test "dialog detects claude trust screen with No selected by default" {
  let screen =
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
  assert_eq(
    @crew.dialog(screen),
    Some({ name: "trust", keys: ["down", "enter"], }),
  )
}

///|
test "dialog detects kimi trust screen in either of its languages" {
  let screen =
    #|  Trust this project?
    #|  ↑↓ navigate · Enter select · Esc exit
    #|
    #|  /private/tmp/x
    #|
    #|  Tool approvals follow your permission settings.
    #|
    #|   ❯ Trust and continue
    #|     Exit
  assert_eq(@crew.dialog(screen), Some({ name: "trust", keys: ["enter"], }))
  let chinese =
    #|  信任这个工作区？
    #|
    #|     信任并继续
    #|   ❯ 退出
  assert_eq(
    @crew.dialog(chinese),
    Some({ name: "trust", keys: ["up", "enter"], }),
  )
}

///|
test "dialog keeps the whole session when kimi's cache expired" {
  let screen =
    #|  This session has been idle for 2h and is ~120k tokens.
    #|  Cache expired — the next message re-sends the entire history at full price.
    #|
    #|  ❯ Compact and continue   one-time compact cost · cheapest way to keep this topic
    #|    Start a new session    zero context cost · best for a new task
    #|    Continue as-is         full history kept · highest cost per turn
    #|    Don't ask me again
  assert_eq(
    @crew.dialog(screen),
    Some({ name: "cache", keys: ["down", "down", "enter"], }),
  )
  // One answered before may still be on the screen above it.
  let answered = "Trust this project?\n❯ Trust and continue\n  Exit\n"
  assert_eq(
    @crew.dialog(answered + screen).map(dialog => dialog.name),
    Some("cache"),
  )
}

///|
test "dialog detects codex model dialog counting options not lines" {
  let screen =
    #|  Approaching rate limits
    #|  Switch to gpt-6-luna for lower credit usage?
    #|› 1. Switch to gpt-6-luna                   Fast and affordable model for easier
    #|                                            tasks.
    #|  2. Keep current model
    #|  3. Keep current model (never show again)  Hide future rate limit reminders
    #|                                            about switching models
    #|  enter select · esc back
  assert_eq(
    @crew.dialog(screen),
    Some({ name: "model", keys: ["down", "enter"], }),
  )
}

///|
test "dialog navigates up when selection is below target and ignores stale scrollback" {
  let up_trust =
    #|Do you trust the contents of this project?
    #|  Yes, I trust this folder
    #|> No, exit
  assert_eq(
    @crew.dialog(up_trust),
    Some({ name: "trust", keys: ["up", "enter"], }),
  )

  let up_model =
    #|  Approaching rate limits
    #|  1. Switch to gpt-6-luna                   Fast and affordable
    #|                                            model
    #|  2. Keep current model
    #|› 3. Keep current model (never show again)  Hide future reminders
  assert_eq(
    @crew.dialog(up_model),
    Some({ name: "model", keys: ["up", "enter"], }),
  )

  let buf = StringBuilder()
  buf.write_string("Trust this folder?\n› 1. Trust and continue\n")
  for i = 0; i < 30; i = i + 1 {
    buf.write_string("working line \{i}\n")
  }
  assert_eq(@crew.dialog(buf.to_string()), None)
  assert_eq(@crew.dialog("just normal output\n> prompt"), None)
}

///|
test "limited matches quota exhaustion phrases and ignores warnings or old lines" {
  let positives = [
    "You have hit your usage limit. Try again in 2 hours.", "Error: Usage Limit Reached",
    "You've hit your limit for this plan", "You hit your session limit, please wait",
    "Sorry, you hit your weekly limit.", "API Error: QUOTA EXCEEDED", "Account quota reached",
    "grpc: RESOURCE_EXHAUSTED", "Billing: Out of Credits", "Error: [provider.api_error] You've reached your usage limit for this billing\n cycle.",
    "You have reached your weekly usage limit", "You exceeded your current quota, please check your plan and billing details",
    "Your account org-1 is suspended due to insufficient balance",
  ]
  for s in positives {
    assert_true(@crew.limited(s))
  }

  let negatives = [
    "", "less than 5% of your weekly limit left", "Approaching rate limits\nSwitch to gpt-6-luna?",
    "weekly limit: only 5% left", "All tests passed", "You've reached the end of the file. The docs name the usage limit",
  ]
  for s in negatives {
    assert_false(@crew.limited(s))
  }

  let buf = StringBuilder()
  buf.write_string("You've hit your limit\n")
  for i = 0; i < 15; i = i + 1 {
    buf.write_string("recent line \{i}\n")
  }
  assert_false(@crew.limited(buf.to_string()))
}

///|
test "tail returns last n non-empty right-trimmed lines" {
  let screen = "  first  \n\n   \n  second \t \r\nthird   \n\n"
  assert_eq(@crew.tail(screen, 2), "  second\nthird")
  assert_eq(@crew.tail(screen, 10), "  first\n  second\nthird")
  assert_eq(@crew.tail(screen, 0), "")
  assert_eq(@crew.tail("   \n\t\n", 5), "")
}

///|
test "place chooses largest pane and split direction" {
  assert_eq(@crew.place([]), None)
  assert_eq(@crew.place([("b1", 80, 24)]), Some(("b1", "right")))
  assert_eq(@crew.place([("b1", 100, 40)]), Some(("b1", "below")))
  assert_eq(@crew.place([("b1", 101, 40)]), Some(("b1", "right")))
  assert_eq(
    @crew.place([("b1", 80, 20), ("b2", 60, 40), ("b3", 90, 20)]),
    Some(("b2", "below")),
  )
}

///|
test "overlap finds equal or directory-prefix paths returning entries of mine" {
  assert_eq(
    @crew.overlap(["./src/", "crew/crew.mbt", "docs", "src2/a.mbt"], [
      "src/a.mbt", "./crew", "README.md", "src",
    ]),
    ["./src/", "crew/crew.mbt"],
  )
  assert_eq(@crew.overlap(["src/a.mbt"], ["src/a.mbt"]), ["src/a.mbt"])
  assert_eq(@crew.overlap(["src"], ["src2/a.mbt"]), [])
  assert_eq(@crew.overlap([], ["src"]), [])
  assert_eq(@crew.overlap(["src"], []), [])
}
