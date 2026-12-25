///|
/// A command's answer, its JSON, as the few lines an agent reads: who has
/// news and its report whole, who still works, what to run next.
pub fn say(answer : Json) -> String {
  match answer {
    { "error": String(_), "faults": Array(faults), .. } =>
      faults
      .map(fault => {
        "error: \{text(fault, "message")}\nfix: \{text(fault, "fix")}"
      })
      .join("\n")
    { "findings": Array([]), .. } =>
      "ready: Rex, stablehand and the engines are there"
    { "findings": Array(findings), .. } =>
      findings
      .map(one => "- \{text(one, "finding")}\n  fix: \{text(one, "fix")}")
      .join("\n")
    { "events": Array(events), "working": Array(working), .. } => {
      let working = if working.is_empty() {
        "none is working now"
      } else {
        "still working: " + working.map(title).join(", ")
      }
      if events.is_empty() {
        "no news; \{working}"
      } else {
        events.map(news).join("\n\n") + "\n\n" + working
      }
    }
    { "workers": Array([]), .. } => "no workers"
    { "workers": Array(workers), .. } =>
      workers
      .map(one => {
        "\{title(one)}: \{text(one, "state")}, \{engine(one)}\{claims(one)}"
      })
      .join("\n")
    { "stopped": Array([]), .. } => "nothing to stop"
    { "stopped": Array(ids), .. } =>
      "stopped " +
      ids
      .map(id => {
        match id {
          String(id) => id
          _ => ""
        }
      })
      .join(", ")
    { "screen": String(screen), .. } => {
      let result = text(answer, "result")
      let result = if result == "" { "" } else { "\n\nLAST REPORT\n\{result}" }
      "\{title(answer)}: \{text(answer, "state")}, \{engine(answer)}\{claims(answer)}\n\nTASK\n\{text(answer, "task")}\{result}\n\nSCREEN\n\{screen}"
    }
    { "warnings": Array(warnings), .. } => {
      let lines = [
        "\{title(answer)}: \{text(answer, "state")}, \{engine(answer)}, in the tab \"\{text(answer, "crew")}\"",
      ]
      for warning in warnings {
        if warning is String(warning) {
          lines.push("warning: \{warning}")
        }
      }
      lines.join("\n")
    }
    { "worker": String(_), .. } => "\{title(answer)}: \{text(answer, "state")}"
    _ => answer.stringify(indent=2)
  }
}

///|
/// A worker's news: what happened, its words, and what to do where that is
/// not plain.
fn news(worker : Json) -> String {
  let id = text(worker, "worker")
  let result = text(worker, "result")
  let head = title(worker)
  match text(worker, "state") {
    "done" => "\{head} is done:\n\{result}"
    "asking" =>
      "\{head} asks:\n\{result}\nanswer it: ringmaster tell \{id} --text \"…\""
    "blocked" =>
      "\{head} is blocked by a dialog in its pane.\nsee it: ringmaster show \{id}; answer it: rex send-key -b \{text(worker, "block")} <key>"
    "silent" =>
      "\{head} stopped without a report, though asked for one.\nsee why: ringmaster show \{id}; then: ringmaster tell \{id} --text \"…\""
    "limited" =>
      "\{head} ran out of quota on \{engine(worker)}, and no other engine has any.\nits edits are kept; see: stablehand status"
    "exited" =>
      "\{head} is gone: its pane or engine ended.\nits edits are kept; start another with the task"
    state => "\{head}: \{state}"
  }
}

///|
/// `worker 3 "api"`.
fn title(worker : Json) -> String {
  "worker \{text(worker, "worker")} \"\{text(worker, "name")}\""
}

///|
/// The engine, its model and account.
fn engine(worker : Json) -> String {
  let model = text(worker, "model")
  let account = text(worker, "account")
  let model = if model == "" { "" } else { " \{model}" }
  let account = if account == "" { "" } else { " (account \{account})" }
  "\{text(worker, "engine")}\{model}\{account}"
}

///|
/// The files a worker has, if it named any.
fn claims(worker : Json) -> String {
  guard worker is { "files": Array([_, ..] as files), .. } else { return "" }
  ", files " +
  files
  .map(file => {
    match file {
      String(file) => file
      _ => ""
    }
  })
  .join(" ")
}

///|
/// The text of the field `name`; empty when it has none.
fn text(json : Json, name : String) -> String {
  match json {
    Object(fields) =>
      match fields.get(name) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}
