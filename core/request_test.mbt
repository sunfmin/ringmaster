///|
test "a list request without all defaults to folding closed reports" {
  let request : @core.Request = @json.from_json({ "command": "list" })
  assert_eq(request, List(all=false))
}

///|
test "every command's request reads back as it was written" {
  let requests : Array[@core.Request] = [
    Start(
      crew="c",
      name="n",
      task=Some("t"),
      task_file=None,
      engine=["codex"],
      file=["a", "b"],
      dir=None,
      kind=Some("tests"),
      after=["x"],
      role=["r"],
    ),
    Plan(crew="c", plan_file="-", dir=Some("d")),
    Wait(worker=["1"], all=true, timeout=Some(5)),
    Tell(worker="1", text=None, text_file=Some("-")),
    List(all=false),
    List(all=true),
    Show(worker="1"),
    Stop(worker=["1", "2"], crew=None, all=false),
    Stop(worker=[], crew=Some("shop"), all=false),
    Edit(
      worker="1",
      task=None,
      task_file=Some("f"),
      file=["a"],
      after=["x"],
      no_after=true,
      engine=["agy"],
      kind=Some("k"),
      role=["r"],
    ),
    Retry(worker="1", engine=["claude/opus"]),
    Take(crew="c"),
    Log(crew=Some("c")),
    Stats(crew=None, kind=Some("k")),
    Done(worker="1", result=Some("r"), result_file=None),
    Ask(worker="1", question=None, question_file=Some("q")),
    Engines,
  ]
  for request in requests {
    assert_eq(round_trip(request), request)
  }
}
