///|
/// What `edit` gives of a task: what is `None`, or an empty list, stays as it
/// is.
#derive(Eq, Default)
priv struct Edited {
  task : String?
  files : Array[String]
  after : Array[String]?
  engines : Array[String]
  kind : String?
  roles : Array[String]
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
  if edited == Default::default() {
    raise Refuse(
      Usage,
      message="nothing to change",
      fix="give what changes, such as `--task-file -` or `--after`",
    )
  }
  if unknown_roles(edited.roles) is Some(refused) {
    return refused
  }
  let id = self.find(name).id
  let wish = choices(edited.engines)
  let block = self.get(id).block
  let after = edited.after.map(names => names.map(name => self.find(name)))
  let tells = edited.task is Some(_) || !edited.files.is_empty()
  // One at a dialog or a limit may go on by itself, with the task it had: its
  // pane is closed, and `retry` starts the new one.
  let sets = if tells {
    "state = CASE WHEN state IN ('limited', 'blocked') THEN 'stopped' ELSE state END"
  } else {
    "name = name"
  }
  if self.amend(id, edited, wish, after, sets~, when=resting) {
    if self.get(id).state == "stopped" {
      self.measure(id)
      close_pane(block)
    }
  } else if after is Some(_) {
    let worker = self.get(id)
    raise Refuse(
      Usage,
      message="\{@crew.say(self.json(worker))}. It waits for none any more.",
      fix="`\{self.command("tell \{id}")}` what to do, or `\{self.stopping([worker])}`, then `edit` and `retry`",
    )
  } else {
    self.amend_live(id, edited, wish, tells~)
  }
  let warnings = self.shared(self.get(id))
  let tab = self.start_ready(id) catch {
    Refuse(NoEngine, message~, ..) => {
      warnings.push(Json::string(message))
      None
    }
    error => raise error
  }
  self.warned(id, warnings, tab?)
}

///|
/// Changes the task of a worker with a pane, and tells it a new text or new
/// files there.
async fn Crew::amend_live(
  self : Crew,
  id : Int64,
  edited : Edited,
  wish : Array[@crew.Choice],
  tells~ : Bool,
) -> Unit {
  let worker = if tells { self.listening(id) } else { self.get(id) }
  // At work again before the text is typed, so a quick report is kept.
  let held = self.amend(
    id,
    edited,
    wish,
    None,
    sets=if tells { again } else { "name = name" },
    when=if tells { hears } else { "1" },
  )
  guard held else { raise self.gone(self.get(id)) }
  if tells {
    let now = self.get(id)
    self.say(
      worker,
      "The director changed your task. This takes the place of the one you had; go on from your edits, and take out by hand those it no longer wants, committed ones too. The rules you were given stand.\n\nTASK\n\{now.task}\n\n\{now.theirs()}",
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
  wish : Array[@crew.Choice],
  after : Array[Worker]?,
  sets~ : String,
  when~ : String,
) -> Bool raise {
  let names = (list : Array[String]) => {
    if list.is_empty() {
      "none"
    } else {
      list.join(", ")
    }
  }
  let mut circle : String? = None
  let (held, _) = self.store.write(dry_run=false, tx => {
    let row = tx.query("SELECT \{columns} FROM workers WHERE id = ?", [
      Int64(id),
    ])
    let before = worker_of(row[0])
    let what = []
    let columns = [sets]
    let params : Array[@moondb.Value] = []
    let put = (column, value, said) => {
      columns.push("\{column} = ?")
      params.push(value)
      what.push(said)
    }
    if edited.task is Some(task) {
      put("task", Text(task), "a new text")
    }
    if !edited.files.is_empty() {
      put(
        "files",
        Text(ToJson::to_json(edited.files).stringify()),
        "files \{names(before.files)} -> \{names(edited.files)}",
      )
    }
    if !wish.is_empty() {
      let had = names(before.wish.map(choice => choice.text()))
      put("wish", kept(wish), "engine \{had} -> \{names(edited.engines)}")
    }
    if edited.kind is Some(kind) {
      put("kind", Text(kind), "kind \{names([before.kind])} -> \{kind}")
    }
    if !edited.roles.is_empty() {
      put(
        "roles",
        Text(edited.roles.join(",")),
        "role \{names(before.roles)} -> \{names(edited.roles)}",
      )
    }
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
      let had = tx
        .query(
          "SELECT name FROM needs JOIN workers ON id = need WHERE worker = ? ORDER BY id",
          [Int64(id)],
        )
        .map(row => row.text(0))
      what.push("after \{names(had)} -> \{names(after.map(w => w.name))}")
      tx.execute("DELETE FROM needs WHERE worker = ?", [Int64(id)])
      need(tx, id, after.map(w => w.id))
    }
    tx.execute(
      "INSERT INTO edits (worker, what, task, at) VALUES (?, ?, ?, ?)",
      [
        Int64(id),
        Text(what.join("; ")),
        nullable(edited.task.map(_ => before.task)),
        Int64(now()),
      ],
    )
    true
  })
  if circle is Some(name) {
    raise Refuse(
      Usage,
      message="`\{name}` waits for worker \{id} itself, or is it: they would wait for each other",
      fix="change what `\{name}` comes after first; nothing was changed",
    )
  }
  held
}

///|
/// A note for each file of `worker` that another at work beside it has too.
fn Crew::shared(self : Crew, worker : Worker) -> Array[Json] raise {
  let warnings = []
  for other in self.beside(worker.id, worker.dir) {
    for file in @crew.overlap(worker.files, other.files) {
      warnings.push(
        Json::string(
          "`\{file}` is also worker \{other.id}'s (\{other.name}): no fault, both may edit it",
        ),
      )
    }
  }
  warnings
}

///|
/// The worker as it is now, with `warnings`.
fn Crew::warned(
  self : Crew,
  id : Int64,
  warnings : Array[Json],
  tab? : String,
) -> @core.Answer raise {
  let json = self.json(self.get(id))
  if json is Object(fields) {
    fields["warnings"] = Json::array(warnings)
    if tab is Some(label) {
      fields["tab"] = Json::string(label)
    }
  }
  said(json)
}
