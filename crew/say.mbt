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
      let parts = events.map(news)
      if events.is_empty() {
        parts.push("no news")
      }
      if answer is { "engines": Array(engines), .. } {
        parts.push("WHAT CAN RUN NOW\n" + engines.map(can_run).join("\n"))
      }
      parts.push(
        if working.is_empty() {
          "none is working now"
        } else {
          "still working: " + working.map(title).join(", ")
        },
      )
      if answer is { "queued": Array([_, ..] as queued), .. } {
        parts.push("queued:\n" + queued.map(line).join("\n"))
      }
      parts.join("\n\n")
    }
    { "answers": Array(answers), "workers": Array(workers), .. } => {
      let parts = workers.map(one => {
        let result = text(one, "result")
        if result == "" {
          line(one)
        } else {
          "\{line(one)}\n\{result}"
        }
      })
      if !answers.is_empty() {
        parts.push("DECIDED FOR THE WORKERS")
      }
      for one in answers {
        parts.push(
          "\{title(one)} asked:\n\{text(one, "question")}\nanswered:\n\{text(one, "answer")}",
        )
      }
      parts.join("\n\n")
    }
    { "engines": Array(engines), "state"? : None, .. } =>
      engines.map(can_run).join("\n")
    { "workers": Array([]), .. } => "no tasks"
    { "workers": Array(workers), .. } =>
      [..workers.map(line), ..warned(answer)].join("\n")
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
      "\{line(answer)}\n\nTASK\n\{text(answer, "task")}\{result}\n\nSCREEN\n\{screen}"
    }
    { "warnings": Array(_), .. } =>
      [
        "\{line(answer)}, in the tab \"\{text(answer, "crew")}\"",
        ..warned(answer),
      ].join("\n")
    { "worker": String(_), .. } => line(answer)
    _ => answer.stringify(indent=2)
  }
}

///|
/// The `warning:` lines of an answer.
fn warned(answer : Json) -> Array[String] {
  guard answer is { "warnings": Array(warnings), .. } else { return [] }
  warnings.map(warning => "warning: " + string(warning))
}

///|
/// The text `json` is.
fn string(json : Json) -> String {
  match json {
    String(text) => text
    _ => ""
  }
}

///|
/// A worker on one line: its state, what it runs on, its files, and what it
/// waits for.
fn line(worker : Json) -> String {
  let waits = match worker {
    { "waits_for": Array([_, ..] as needs), .. } =>
      ", after " + needs.map(string).join(", ")
    { "waits_for": Array(_), .. } => ", can start"
    _ => ""
  }
  "\{title(worker)}: \{text(worker, "state")}\{engine(worker)}\{claims(worker)}\{waits}"
}

///|
/// A row of `engines`, on one line, its models on another.
fn can_run(row : Json) -> String {
  let group = text(row, "group")
  let group = if group == "" { "" } else { ", \{group}" }
  let windows = match row {
    { "windows": Array(windows), .. } =>
      windows
      .map(window => {
        let used = match window {
          { "used_percent": Number(used, ..), .. } =>
            "\{used.round().to_int()}%"
          _ => "?"
        }
        "\{text(window, "account")} \{text(window, "window")} \{used} used, resets in \{text(window, "resets_in")}"
      })
      .join("; ")
    _ => ""
  }
  let windows = if windows == "" { "quota not known" } else { windows }
  let can = if row is { "can_start": True, .. } { "can start" } else { "FULL" }
  let working = match row {
    { "working": Number(n, ..), .. } if n > 0.0 =>
      "; \{n.to_int()} at work on it"
    _ => ""
  }
  let models = match row {
    { "models": Array([_, ..] as models), .. } =>
      "\n  models: " + models.map(string).join(", ")
    _ => ""
  }
  "\{text(row, "engine")}\{group}: \{can} (\{windows})\{working}\{models}"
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
      "\{head} ran out of quota\{engine(worker)}, and none of its engines has any.\nits edits are kept; choose another: ringmaster retry \{id} --engine <ENGINE[/MODEL]>"
    "exited" =>
      "\{head} is gone: its pane or engine ended.\nits edits are kept; give its task to a new one: ringmaster retry \{id}"
    state => "\{head}: \{state}"
  }
}

///|
/// `worker 3 "api"`.
fn title(worker : Json) -> String {
  "worker \{text(worker, "worker")} \"\{text(worker, "name")}\""
}

///|
/// What the worker runs on, `, on claude opus (account felix)`; before it
/// starts, what it may run on.
fn engine(worker : Json) -> String {
  let name = text(worker, "engine")
  if name == "" {
    return match worker {
      { "engines": Array([_, ..] as wish), .. } =>
        ", for " + wish.map(string).join(" or ")
      _ => ""
    }
  }
  let model = text(worker, "model")
  let account = text(worker, "account")
  let model = if model == "" { "" } else { " \{model}" }
  let account = if account == "" { "" } else { " (account \{account})" }
  ", on \{name}\{model}\{account}"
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
