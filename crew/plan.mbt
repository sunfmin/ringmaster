///|
/// An engine to run on, with one of its models if any is named.
#derive(Eq, Debug)
pub(all) struct Choice {
  engine : Engine
  model : String?
}

///|
/// Reads `codex` or `claude/opus`.
pub fn Choice::parse(text : String) -> Choice? {
  let (name, model) = match text.find("/") {
    Some(slash) => (text[:slash].to_owned(), Some(text[slash + 1:].to_owned()))
    None => (text, None)
  }
  guard model != Some("") && Engine::parse(name) is Some(engine) else {
    return None
  }
  Some({ engine, model, })
}

///|
/// The choice as [Choice::parse] reads it.
pub fn Choice::text(self : Choice) -> String {
  match self.model {
    Some(model) => "\{self.engine.name()}/\{model}"
    None => self.engine.name()
  }
}

///|
/// A task of a plan, as its file states it.
#derive(Eq, Debug)
pub(all) struct Planned {
  name : String
  files : Array[String]
  after : Array[String]
  engines : Array[Choice]
  kind : String
  roles : Array[String]
  task : String
}

///|
/// Reads a plan: each task under a line `=== name`, its headers (`files:`,
/// `after:`, `engine:`, `kind:`, `role:`) up to the first blank line, then its text.
/// `known` are the names queued before, which `after` may also name. Answers
/// the tasks in their order, or every fault, a sentence each.
pub fn parse_plan(
  text : String,
  known : Array[String],
) -> Result[Array[Planned], Array[String]] {
  let faults : Array[String] = []
  let plan : Array[Planned] = []
  let mut lines : Array[String] = []
  let mut name : String? = None
  let close = () => {
    match name {
      Some(name) => plan.push(planned(name, lines, faults))
      None =>
        if lines.any(line => !line.trim().is_empty()) {
          faults.push("the plan has text before its first `=== name`")
        }
    }
    lines = []
  }
  for line in text.split("\n") {
    if line is [.. "=== ", .. rest] {
      close()
      name = Some(rest.trim().to_owned())
    } else {
      lines.push(line.to_owned())
    }
  }
  close()
  if plan.is_empty() {
    faults.push("the plan has no task: each starts with a line `=== name`")
  }
  let names = plan.map(task => task.name)
  for i, name in names {
    if name == "" {
      faults.push("a `===` line names no task")
    } else if names[:i].contains(name) {
      faults.push("two tasks are named `\{name}`")
    }
  }
  for task in plan {
    for need in task.after {
      if !names.contains(need) && !known.contains(need) {
        faults.push("`\{task.name}` is after `\{need}`, which is no task")
      }
    }
  }
  let circle = plan.filter(task => comes_after(plan, task.name, task.name))
  if !circle.is_empty() {
    faults.push(
      "these wait for each other in a circle: " +
      circle.map(task => "`\{task.name}`").join(", "),
    )
  }
  if faults.is_empty() {
    Ok(plan)
  } else {
    Err(faults)
  }
}

///|
/// The task `name` from its `lines`, what is wrong with it added to `faults`.
fn planned(
  name : String,
  lines : Array[String],
  faults : Array[String],
) -> Planned {
  let mut files = []
  let mut after = []
  let engines = []
  let mut kind = ""
  let mut roles = []
  let mut body = lines.length()
  for i, line in lines {
    if line.trim().is_empty() {
      body = i
      break
    }
    guard line.find(":") is Some(colon) else {
      faults.push(
        "`\{name}`: `\{line}` is no header; a blank line goes before the task's text",
      )
      continue
    }
    let value = line[colon + 1:].trim().to_owned()
    match line[:colon].trim() {
      "files" => files = listed(value)
      "after" => after = listed(value)
      "kind" => kind = value
      "role" => roles = listed(value)
      "engine" =>
        for item in listed(value) {
          match Choice::parse(item) {
            Some(choice) => engines.push(choice)
            None =>
              faults.push(
                "`\{name}`: no engine `\{item}`; there are codex, agy, claude and kimi, each with a /model if you like",
              )
          }
        }
      header =>
        faults.push(
          "`\{name}`: no header `\{header}`; there are files, after, engine, kind and role",
        )
    }
  }
  let task = lines[body:].join("\n").trim().to_owned()
  if task == "" {
    faults.push("`\{name}` has no text after its headers and a blank line")
  }
  { name, files, after, engines, kind, roles, task, }
}

///|
/// The items of a comma list.
fn listed(text : String) -> Array[String] {
  text
  .split(",")
  .map(item => item.trim().to_owned())
  .filter(item => item != "")
  .collect()
}

///|
/// Whether the task `name` comes after `earlier`, directly or through others.
fn comes_after(plan : Array[Planned], name : String, earlier : String) -> Bool {
  let seen : Array[String] = []
  let rest = [name]
  while rest.pop() is Some(name) {
    for task in plan {
      if task.name == name {
        for need in task.after {
          if need == earlier {
            return true
          }
          if !seen.contains(need) {
            seen.push(need)
            rest.push(need)
          }
        }
      }
    }
  }
  false
}

///|
/// A note for each file given to two tasks that may run at the same time:
/// neither comes after the other.
pub fn clashes(plan : Array[Planned]) -> Array[String] {
  let warnings = []
  for i, one in plan {
    for other in plan[i + 1:] {
      if comes_after(plan, one.name, other.name) ||
        comes_after(plan, other.name, one.name) {
        continue
      }
      for file in overlap(one.files, other.files) {
        warnings.push(
          "`\{file}` is both `\{one.name}`'s and `\{other.name}`'s, which may run at once: no fault, both may edit it",
        )
      }
    }
  }
  warnings
}
