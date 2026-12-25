///|
test "each engine's record is read to the same counts" {
  // Claude Code writes a message again as it grows: the last stands.
  assert_eq(
    @crew.Engine::Claude.usage(
      (
        #|{"type":"user","message":{"role":"user","content":"hi"}}
        #|{"type":"assistant","message":{"id":"m1","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":30,"cache_read_input_tokens":100,"output_tokens":1}}}
        #|{"type":"assistant","message":{"id":"m1","model":"claude-haiku-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":30,"cache_read_input_tokens":100,"output_tokens":40}}}
        #|{"type":"assistant","message":{"id":"m2","model":"claude-haiku-5-5","usage":{"input_tokens":3,"cache_creation_input_tokens":0,"cache_read_input_tokens":130,"output_tokens":5}}}
        #|{"type":"assistant","message":{"id":"m3","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}
      ),
    ),
    Some({
      model: Some("claude-haiku-5-5"),
      effort: None,
      calls: 2,
      input: 5,
      cached: 230,
      written: 30,
      output: 45,
    }),
  )
  // codex states the whole so far, and its input holds what was cached.
  assert_eq(
    @crew.Engine::Codex.usage(
      (
        #|{"type":"turn_context","payload":{"model":"gpt-6.3-astra","effort":"high"}}
        #|{"type":"event_msg","payload":{"type":"token_count","info":null}}
        #|{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":60,"cache_write_input_tokens":0,"output_tokens":7}}}}
        #|{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":300,"cached_input_tokens":240,"cache_write_input_tokens":0,"output_tokens":20}}}}
      ),
    ),
    Some({
      model: Some("gpt-6.3-astra"),
      effort: Some("high"),
      calls: 2,
      input: 60,
      cached: 240,
      written: 0,
      output: 20,
    }),
  )
  assert_eq(
    @crew.Engine::Agy.usage(
      (
        #|{"step_index":0,"source":"USER_EXPLICIT","content":"hi"}
        #|{"step_index":1,"source":"MODEL","model":"gemini-4-neon-high","input_tokens":10,"cache_read_tokens":0,"output_tokens":3}
        #|{"step_index":5,"source":"MODEL","model":"gemini-4-neon-high","input_tokens":4,"cache_read_tokens":10,"output_tokens":2}
      ),
    ),
    Some({
      model: Some("gemini-4-neon-high"),
      effort: None,
      calls: 2,
      input: 14,
      cached: 10,
      written: 0,
      output: 5,
    }),
  )
  assert_eq(@crew.Engine::Codex.usage("not json\n{}"), None)
}

///|
test "runs are compared within their kind, by the medians of those done" {
  let run = (on : String, outcome : String, seconds : Double, output : Double) => {
    let json : Json = {
      "engine": "claude",
      "model": Json::string(on),
      "kind": "test",
      "outcome": Json::string(outcome),
      "seconds": Json::number(seconds),
      "input": 10,
      "written": 0,
      "cached": 5,
      "output": Json::number(output),
    }
    json
  }
  let rows = @crew.compare([
    run("opus", "done", 90, 100),
    run("haiku", "done", 10, 20),
    run("haiku", "done", 30, 40),
    run("haiku", "exited", 900, 1),
  ])
  assert_eq(
    rows.map(row => {
      guard row
        is {
          "on": String(on),
          "runs": Number(runs, ..),
          "seconds": Number(seconds, ..),
          "new_tokens": Number(tokens, ..),
          ..
        } else {
        fail("no row")
      }
      (on, runs, seconds, tokens)
    }),
    [("claude/haiku", 3, 20, 40), ("claude/opus", 1, 90, 110)],
  )
}

///|
test "kinds are told apart, and the median of two is their mean" {
  let run = (kind : String, seconds : Double) => {
    let json : Json = {
      "engine": "agy",
      "kind": Json::string(kind),
      "outcome": "done",
      "seconds": Json::number(seconds),
    }
    json
  }
  let rows = @crew.compare([run("a", 1), run("b", 10), run("b", 20)])
  assert_eq(
    rows.map(row => {
      guard row
        is {
          "kind": String(kind),
          "on": String(on),
          "seconds": Number(seconds, ..),
          "measured": Number(measured, ..),
          ..
        } else {
        fail("no row")
      }
      (kind, on, seconds, measured)
    }),
    [("a", "agy", 1, 0), ("b", "agy", 15, 0)],
  )
}
