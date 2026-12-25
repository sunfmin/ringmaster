///|
/// What `edit` gives of a task: what is `None` stays as it is.
priv struct Edited {
  task : String?
  files : Array[String]?
  after : Array[String]?
  engines : Array[String]?
  kind : String?
}

///|
/// Holds of a worker with no pane that takes text: a change of its task is
/// kept for when it starts.
let resting : String = "state IN ('queued', 'stopped', 'exited', 'limited', 'blocked')"

///|
/// `edit`: the task of `name`, changed as `edited` says. A worker at rest
/// starts with the change; one with a pane is told it.
async fn Crew::edit(
  self : Crew,
  name : String,
  edited : Edited,
) -> @core.Answer {
  if edited
    is { task: None, files: None, after: None, engines: None, kind: None, } {
    raise Refuse(
      Usage,
      message="nothing to change",
      fix="give what changes, such as `--task-file -` or `--after`",
    )
  }
  let id = self.find(name).id
  let wish = edited.engines.map(choices)
  let after = edited.after.map(names => names.map(name => self.find(name)))
  if !self.amend(id, edited, wish, after, when=resting) {
    if after is Some(_) {
      let worker = self.get(id)
      raise Refuse(
        Usage,
        message="worker \{id} (\{worker.name}) is \{worker.state}: it waits for none any more",
        fix="`\{@core.binary} tell` it what to do, or `\{@core.binary} stop` it, then `edit` and `retry`",
      )
    }
    self.amend_live(id, edited, wish)
  }
  let warnings = self.shared(self.get(id))
  if self.ready().iter().find_first(w => w.id == id) is Some(worker) {
    self.begin(worker) catch {
      Refuse(NoEngine, message~, ..) => warnings.push(Json::string(message))
      error => raise error
    }
    self.settle(id)
  }
  let json = self.json(self.get(id))
  if json is Object(fields) {
    fields["warnings"] = Json::array(warnings)
  }
  said(json)
}

///|
/// Changes the task of a worker with a pane, and tells it a new text or new
/// files there.
async fn Crew::amend_live(
  self : Crew,
  id : Int64,
  edited : Edited,
  wish : Array[@crew.Choice]?,
) -> Unit {
  let tells = edited.task is Some(_) || edited.files is Some(_)
  let worker = if tells { self.listening(id) } else { self.get(id) }
  // At work again before the text is typed, so a quick report is kept.
  let held = self.amend(
    id,
    edited,
    wish,
    None,
    sets=if tells { again } else { "" },
    when=if tells { hears } else { "1" },
  )
  guard held else { raise gone(self.get(id)) }
  if tells {
    let now = self.get(id)
    let files = if now.files.is_empty() {
      "whatever the task needs"
    } else {
      now.files.join(", ")
    }
    self.say(
      worker,
      "The director changed your task. This takes the place of the one you had; go on from your edits, and undo those it no longer wants.\n\nTASK\n\{now.task}\n\nYOUR FILES: \{files}",
    )
  }
}

///|
/// Writes the change, and what it was, where `when` holds, with `sets`
/// beside it: all of it or none. Answers whether it held.
fn Crew::amend(
  self : Crew,
  id : Int64,
  edited : Edited,
  wish : Array[@crew.Choice]?,
  after : Array[Worker]?,
  sets~ : String = "",
  when~ : String,
) -> Bool raise {
  let before = self.get(id)
  let names = (list : Array[String]) => {
    if list.is_empty() {
      "none"
    } else {
      list.join(", ")
    }
  }
  let what = []
  let columns = if sets == "" { [] } else { [sets] }
  let params : Array[@moondb.Value] = []
  if edited.task is Some(task) {
    what.push("a new text")
    columns.push("task = ?")
    params.push(Text(task))
  }
  if edited.files is Some(files) {
    what.push("files \{names(before.files)} -> \{names(files)}")
    columns.push("files = ?")
    params.push(Text(ToJson::to_json(files).stringify()))
  }
  if wish is Some(wish) {
    let text = (wish : Array[@crew.Choice]) => {
      names(wish.map(choice => choice.text()))
    }
    what.push("engine \{text(before.wish)} -> \{text(wish)}")
    columns.push("wish = ?")
    params.push(kept(wish))
  }
  if edited.kind is Some(kind) {
    what.push("kind \{names([before.kind])} -> \{kind}")
    columns.push("kind = ?")
    params.push(Text(kind))
  }
  if after is Some(after) {
    what.push(
      "after \{names(self.needs(id).map(w => w.name))} -> \{names(after.map(w => w.name))}",
    )
    // One column is always set.
    columns.push("name = name")
  }
  let mut circle : String? = None
  let (held, _) = self.store.write(dry_run=false, tx => {
    if after is Some(after) {
      for need in after {
        let waits = tx.query(
          "WITH RECURSIVE up(id) AS (SELECT ? UNION SELECT need FROM needs JOIN up ON needs.worker = up.id) SELECT 1 FROM up WHERE id = ?",
          [Int64(need.id), Int64(id)],
        )
        if !waits.is_empty() {
          circle = Some(need.name)
          return true
        }
      }
    }
    guard change(tx, id, columns.join(", "), params, when~) else {
      return false
    }
    if after is Some(after) {
      tx.execute("DELETE FROM needs WHERE worker = ?", [Int64(id)])
      need(tx, id, after.map(w => w.id))
    }
    tx.execute(
      "INSERT INTO edits (worker, what, task, at) VALUES (?, ?, ?, ?)",
      [
        Int64(id),
        Text(what.join("; ")),
        if edited.task is Some(_) {
          Text(before.task)
        } else {
          Null
        },
        Int64(now()),
      ],
    )
    true
  })
  if circle is Some(name) {
    raise Refuse(
      Usage,
      message="`\{name}` waits for worker \{id} (\{before.name}) itself: they would wait for each other",
      fix="change what `\{name}` comes after first; nothing was changed",
    )
  }
  held
}

///|
/// A warning for each file of `worker` that another at work beside it has.
fn Crew::shared(self : Crew, worker : Worker) -> Array[Json] raise {
  let warnings = []
  for other in self.beside(worker.id, worker.dir) {
    for file in @crew.overlap(worker.files, other.files) {
      warnings.push(
        Json::string(
          "`\{file}` is also worker \{other.id}'s (\{other.name}): both may edit it",
        ),
      )
    }
  }
  warnings
}
