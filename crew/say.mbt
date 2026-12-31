///|
/// A command's answer, its JSON, as the few lines an agent reads: who has
/// news and its report whole, who still works, what to run next. It may add a
/// `place` to the workers in `answer`. `on` ends each command it prints: the
/// option that names the store, where one is needed.
pub fn say(answer : Json, on~ : String = "") -> String {
  name_places(answer)
  // One shape after another, not one `match` of them all: the compiler
  // writes that out for every mix of their fields, and each shape doubles it.
  if list(answer, "faults") is Some(faults) {
    return faults
      .map(fault => {
        "error: \{text(fault, "message")}\nfix: \{text(fault, "fix")}"
      })
      .join("\n")
  }
  if list(answer, "findings") is Some(findings) {
    return if findings.is_empty() {
      "ready: Rex, stablehand and the engines are there"
    } else {
      findings
      .map(one => "- \{text(one, "finding")}\n  fix: \{text(one, "fix")}")
      .join("\n")
    }
  }
  if list(answer, "compared") is Some(rows) {
    return if rows.is_empty() {
      "no run has ended yet"
    } else {
      stats(rows, answer)
    }
  }
  if list(answer, "events") is Some(events) {
    return waited(events, answer, on)
  }
  if list(answer, "answers") is Some(answers) {
    return logged(answers, answer)
  }
  if list(answer, "workers") is Some(workers) {
    let lines = [..workers.map(line), ..warned(answer)]
    if list(answer, "closed_names") is Some([_, ..] as names) {
      lines.push(
        "\{names.length()} done, panes closed: " + names.map(string).join(", "),
      )
    }
    return if lines.is_empty() { "no tasks" } else { lines.join("\n") }
  }
  if list(answer, "stopped") is Some(ids) {
    return if ids.is_empty() {
      "nothing to stop"
    } else {
      "stopped " + ids.map(string).join(", ")
    }
  }
  if text(answer, "worker") == "" {
    return match list(answer, "engines") {
      Some(engines) => engines.map(can_run).join("\n")
      None => answer.stringify(indent=2)
    }
  }
  if answer is { "screen": String(screen), .. } {
    let result = text(answer, "result")
    let result = if result == "" { "" } else { "\n\nLAST REPORT\n\{result}" }
    return "\{line(answer)}\n\nTASK\n\{text(answer, "task")}\{result}\n\nSCREEN\n\{screen}"
  }
  if list(answer, "warnings") is Some(_) {
    let tab = text(answer, "tab")
    let location = if tab == "" { "" } else { ", in the tab \"\{tab}\"" }
    return [line(answer) + location, ..warned(answer)].join("\n")
  }
  line(answer)
}

///|
/// The list `json` has as `name`.
fn list(json : Json, name : String) -> Array[Json]? {
  if json is Object(fields) && fields.get(name) is Some(Array(items)) {
    Some(items)
  } else {
    None
  }
}

///|
/// Gives each worker `answer` shows, and each that one waits for, a `place`,
/// when they are in more than one directory: the directory's name, or its whole
/// path where two have one name. One waited for is `told` by its id when
/// another of its name is in its directory.
fn name_places(answer : Json) -> Unit {
  let workers = [answer]
  for key in ["workers", "events", "working", "queued", "awaiting_review"] {
    workers.append(list(answer, key).unwrap_or([]))
  }
  let needs = workers
    .map(worker => list(worker, "needs").unwrap_or([]))
    .flatten()
  let dir = worker => text(worker, "dir")
  let shown = [..workers, ..needs].filter(worker => dir(worker) != "")
  for need in needs {
    if need is Object(fields) &&
      shown.any(other => {
        text(other, "name") == text(need, "name") &&
        dir(other) == dir(need) &&
        text(other, "worker") != text(need, "worker")
      }) {
      fields["told"] = Json::string("worker \{text(need, "worker")}, ")
    }
  }
  guard shown.any(worker => dir(worker) != dir(shown[0])) else { return }
  let base = worker => {
    dir(worker).split("/").last().map(name => name.to_owned()).unwrap_or("")
  }
  let alike = shown.any(one => {
    shown.any(two => dir(one) != dir(two) && base(one) == base(two))
  })
  let place = worker => if alike { dir(worker) } else { base(worker) }
  for worker in shown {
    if worker is Object(fields) {
      fields["place"] = Json::string(" in \{place(worker)}")
    }
  }
}

///|
/// The answer of `wait`: its `events`, and who goes on.
fn waited(events : Array[Json], answer : Json, on : String) -> String {
  let parts = events.map(worker => news(worker, on))
  if events.is_empty() {
    parts.push("no news")
  }
  if list(answer, "engines") is Some(engines) {
    parts.push("WHAT CAN RUN NOW\n" + engines.map(can_run).join("\n"))
  }
  let working = list(answer, "working").unwrap_or([])
  parts.push(
    if working.is_empty() {
      (
        #|none is working now
        #|Is anything ready to hand out? Start it now, before you do anything yourself. A small fix may be yours if it takes one try; if it needs a second, `ringmaster tell` a worker. Run the full gate after the review, not before.
      )
    } else {
      "still working: " + working.map(title).join(", ")
    },
  )
  if list(answer, "queued") is Some([_, ..] as queued) {
    parts.push("queued:\n" + queued.map(line).join("\n"))
  }
  if list(answer, "awaiting_review") is Some([_, ..] as review) {
    let names = review.map(title).join(", ")
    parts.push(
      "To close after review: \{names}\n\{text(answer, "stop_command")}",
    )
  }
  parts.join("\n\n")
}

///|
/// The answer of `log`: each task with its report, then what was decided.
fn logged(answers : Array[Json], answer : Json) -> String {
  let parts = list(answer, "workers")
    .unwrap_or([])
    .map(one => {
      let result = text(one, "result")
      let result = if result == "" { "" } else { "\n\{result}" }
      "\{line(one)}\{spent(one)}\{result}"
    })
  if !answers.is_empty() {
    parts.push("DECIDED FOR THE WORKERS")
  }
  for one in answers {
    parts.push(
      "\{title(one)} asked:\n\{text(one, "question")}\nanswered:\n\{text(one, "answer")}",
    )
  }
  if list(answer, "edits") is Some([_, ..] as edits) {
    parts.push(
      "TASKS CHANGED\n" +
      edits.map(one => "\{title(one)}: \{text(one, "what")}").join("\n"),
    )
  }
  parts.join("\n\n")
}

///|
/// The `note:` lines of an answer.
fn warned(answer : Json) -> Array[String] {
  guard answer is { "warnings": Array(warnings), .. } else { return [] }
  warnings.map(warning => "note: " + string(warning))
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
/// An open pane can still take another task. Both kinds of report are
/// `done` for dependencies and JSON readers.
fn state(worker : Json) -> String {
  let state = text(worker, "state")
  guard state == "done" && text(worker, "block") != "" else { return state }
  let ago = if worker is { "report_age_seconds": Number(_, ..), .. } {
    ", reported \{duration(count(worker, "report_age_seconds"))} ago"
  } else {
    ""
  }
  "awaiting review (pane open\{ago})"
}

///|
/// A worker on one line: its state, what it runs on, its files, and what it
/// waits for.
fn line(worker : Json) -> String {
  let waits = match list(worker, "needs") {
    Some([_, ..] as needs) => ", after " + needs.map(needed).join(", ")
    Some(_) => ", can start"
    None => ""
  }
  "\{title(worker)}: \{state(worker)}\{engine(worker)}\{roles(worker)}\{claims(worker)}\{waits}"
}

///|
/// One that a worker waits for: `api in shop (working)`.
fn needed(need : Json) -> String {
  "\{text(need, "name")}\{text(need, "place")} (\{text(need, "told")}\{text(need, "state")})"
}

///|
/// What the latest run of a worker took, ` [1m 5s, 8.2k new tokens, 90k
/// cached, haiku]`.
fn spent(worker : Json) -> String {
  guard worker is { "run": run, .. } else { return "" }
  " [\{took(run)}]"
}

///|
/// What a run took, and on what.
fn took(run : Json) -> String {
  let tokens = if run is { "output": Number(_, ..), .. } {
    "\{amount(new_tokens(run))} new tokens, \{amount(count(run, "cached"))} cached"
  } else {
    "tokens not known"
  }
  "\{duration(count(run, "seconds"))}, \{tokens}, \{ran_on(run)}"
}

///|
/// The answer of `stats`: a line for each engine and model within a kind,
/// then each run of the crew asked for.
fn stats(rows : Array[Json], answer : Json) -> String {
  let lines = ["MEDIANS OF THE RUNS DONE, the quickest first within a kind"]
  for row in rows {
    let kind = text(row, "kind")
    let kind = if kind == "" { "no kind" } else { kind }
    let done = count(row, "done")
    let medians = if done == 0L {
      "none done"
    } else if count(row, "measured") == 0L {
      "\{duration(count(row, "seconds"))}, tokens not known"
    } else {
      "\{duration(count(row, "seconds"))}, \{amount(count(row, "new_tokens"))} new tokens, \{amount(count(row, "cached_tokens"))} cached"
    }
    lines.push(
      "\{kind}: \{text(row, "on")}: \{medians} (\{done} done of \{count(row, "runs")})",
    )
  }
  if answer is { "runs": Array(runs), .. } {
    lines.push("")
    lines.push("RUNS")
    let mut work = 0L
    let mut tokens = 0L
    for run in runs {
      work += count(run, "seconds")
      tokens += new_tokens(run)
      lines.push("\{title(run)}: \{text(run, "outcome")}, \{took(run)}")
    }
    lines.push("")
    lines.push(
      "the crew took \{duration(count(answer, "crew_seconds"))} for \{duration(work)} of work, and \{amount(tokens)} new tokens",
    )
  }
  lines.join("\n")
}

///|
/// Seconds as `1h 2m`, `3m 4s` or `5s`.
fn duration(seconds : Int64) -> String {
  if seconds >= 3600 {
    "\{seconds / 3600}h \{seconds % 3600 / 60}m"
  } else if seconds >= 60 {
    "\{seconds / 60}m \{seconds % 60}s"
  } else {
    "\{seconds}s"
  }
}

///|
/// A count of tokens, `950`, `8.2k` or `1.3M`.
fn amount(n : Int64) -> String {
  let tenth = (unit : Int64, name : String) => {
    let tenths = (n * 10 + unit / 2) / unit
    "\{tenths / 10}.\{tenths % 10}\{name}"
  }
  if n >= 1000000 {
    tenth(1000000, "M")
  } else if n >= 1000 {
    tenth(1000, "k")
  } else {
    n.to_string()
  }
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
  let can = if row is { "can_start": True, .. } {
    "can start"
  } else if row is { "windows": Array([_, ..]), .. } {
    "FULL"
  } else {
    "cannot start, \{text(row, "why")}"
  }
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
fn news(worker : Json, on : String) -> String {
  let id = text(worker, "worker")
  let result = text(worker, "result")
  let head = title(worker)
  match text(worker, "state") {
    "done" => "\{head} is \{state(worker)}\{spent(worker)}:\n\{result}"
    "asking" =>
      "\{head} asks:\n\{result}\nanswer it: ringmaster tell \{id} --text \"…\"\{on}"
    "blocked" =>
      "\{head} is blocked by a dialog in its pane.\nsee it: ringmaster show \{id}\{on}; answer it: rex send-key -b \{text(worker, "block")} <key>"
    "silent" =>
      "\{head} stopped without a report, though asked for one.\nsee why: ringmaster show \{id}\{on}; then: ringmaster tell \{id} --text \"…\"\{on}"
    "limited" =>
      "\{head} ran out of quota\{engine(worker)}, and none of its engines has any.\nits edits are kept; choose another: ringmaster retry \{id} --engine <ENGINE[/MODEL]>\{on}"
    "exited" =>
      "\{head} is gone: its pane or engine ended.\nits edits are kept; give its task to a new one: ringmaster retry \{id}\{on}"
    state => "\{head}: \{state}"
  }
}

///|
/// `worker 3 "api"`, and ` in shop` where [name_places] gave it a place.
fn title(worker : Json) -> String {
  "worker \{text(worker, "worker")} \"\{text(worker, "name")}\"\{text(worker, "place")}"
}

///|
/// What the worker runs on, `, on claude opus (account felix)`; before it
/// starts, what it may run on.
fn engine(worker : Json) -> String {
  let name = text(worker, "engine")
  if name == "" {
    return listed_as(worker, "engines", ", for ", " or ")
  }
  let model = text(worker, "model")
  let account = text(worker, "account")
  let model = if model == "" { "" } else { " \{model}" }
  let account = if account == "" { "" } else { " (account \{account})" }
  ", on \{name}\{model}\{account}"
}

///|
/// The roles a worker works under, if any.
fn roles(worker : Json) -> String {
  listed_as(worker, "roles", ", as ", " and ")
}

///|
/// The files a worker has, if it named any.
fn claims(worker : Json) -> String {
  listed_as(worker, "files", ", files ", " ")
}

///|
/// `prefix` and the items of the list `name`; empty when it has none.
fn listed_as(
  worker : Json,
  name : String,
  prefix : String,
  between : String,
) -> String {
  guard list(worker, name) is Some([_, ..] as items) else { return "" }
  prefix + items.map(string).join(between)
}

///|
/// The text of the field `name`; empty when it has none.
fn text(json : Json, name : String) -> String {
  guard json is Object(fields) else { return "" }
  fields.get(name).map(string).unwrap_or("")
}
