///|
/// A director's crew: the store its workers are kept in, and the pane the
/// director runs in, whose workers it sees.
priv struct Crew {
  store : @db.Store
  db : String
  director : String
}

///|
/// A worker, as the store keeps it.
priv struct Worker {
  id : Int64
  crew : String
  name : String
  engine : @crew.Engine
  model : String?
  account : String?
  dir : String
  block : String
  files : Array[String]
  task : String
  state : String
  result : String?
  nudged : Bool
  idle_since : Int64?
  started_at : Int64
  presses : Int32
}

///|
/// The columns `worker_of` reads, in its order.
let columns : String = "id, name, engine, model, account, dir, block, files, task, state, result, nudged, idle_since, started_at, crew, presses"

///|
fn worker_of(row : @moondb.Row) -> Worker raise {
  let maybe = i => if row.is_null(i) { None } else { Some(row.text(i)) }
  {
    id: row.int64(0),
    crew: row.text(14),
    presses: row.int(15),
    name: row.text(1),
    engine: @crew.Engine::parse(row.text(2)).unwrap_or(Codex),
    model: maybe(3),
    account: maybe(4),
    dir: row.text(5),
    block: row.text(6),
    files: @json.from_json(@json.parse(row.text(7))),
    task: row.text(8),
    state: row.text(9),
    result: maybe(10),
    nudged: row.int(11) == 1,
    idle_since: if row.is_null(12) {
      None
    } else {
      Some(row.int64(12))
    },
    started_at: row.int64(13),
  }
}

///|
/// The worker's fields, as every command answers them.
fn Worker::fields(self : Worker) -> Map[String, Json] {
  let maybe = (text : String?) => {
    match text {
      Some(text) => Json::string(text)
      None => Json::null()
    }
  }
  {
    "worker": Json::string(self.id.to_string()),
    "crew": Json::string(self.crew),
    "name": Json::string(self.name),
    "engine": Json::string(self.engine.name()),
    "model": maybe(self.model),
    "account": maybe(self.account),
    "dir": Json::string(self.dir),
    "block": Json::string(self.block),
    "files": Json::array(self.files.map(file => Json::string(file))),
    "state": Json::string(self.state),
    "result": maybe(self.result),
  }
}

///|
fn Worker::json(self : Worker) -> Json {
  Json::object(self.fields())
}

///|
/// Now, in milliseconds since the epoch.
fn now() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
/// A text or null, as SQL takes it.
fn nullable(text : String?) -> @moondb.Value {
  match text {
    Some(text) => Text(text)
    None => Null
  }
}

///|
/// Every worker of this director, oldest first.
fn Crew::mine(self : Crew) -> Array[Worker] raise {
  self.store.read(tx => {
    tx
    .query("SELECT \{columns} FROM workers WHERE director = ? ORDER BY id", [
      Text(self.director),
    ])
    .map(worker_of)
  })
}

///|
/// The worker `id`, whoever directs it.
fn Crew::get(self : Crew, id : Int64) -> Worker raise {
  let rows = self.store.read(tx => {
    tx.query("SELECT \{columns} FROM workers WHERE id = ?", [Int64(id)])
  })
  guard rows is [row, ..] else { raise no_worker(id.to_string()) }
  worker_of(row)
}

///|
fn no_worker(name : String) -> Error {
  Refuse(
    NoWorker,
    message="no worker `\{name}`",
    fix="`\{@core.binary} list` lists them",
  )
}

///|
/// The worker `name` names: an id, or the latest of this director's of that
/// name.
fn Crew::find(self : Crew, name : String) -> Worker raise {
  let id = Some(@string.parse_int64(name)) catch { _ => None }
  if id is Some(id) {
    return self.get(id)
  }
  let named = self.mine().filter(w => w.name == name)
  guard named.last() is Some(worker) else { raise no_worker(name) }
  worker
}

///|
/// Sets `sets` of the worker `id` where `when` holds, recording the change.
/// Answers whether it held: of two that try at once, one does.
fn Crew::set(
  self : Crew,
  id : Int64,
  sets : String,
  params : Array[@moondb.Value],
  when~ : String = "1",
) -> Bool raise {
  let read = "SELECT \{columns} FROM workers WHERE id = ? AND (\{when})"
  let (held, _) = self.store.write(dry_run=false, tx => {
    guard tx.query(read, [Int64(id)]) is [row, ..] else { return false }
    let before = worker_of(row).json()
    tx.execute("UPDATE workers SET \{sets} WHERE id = ?", [..params, Int64(id)])
    let after = worker_of(
      tx.query("SELECT \{columns} FROM workers WHERE id = ?", [Int64(id)])[0],
    ).json()
    tx.change(
      kind="worker",
      id=id.to_string(),
      from=Some(before),
      to=Some(after),
    )
    true
  })
  held
}

///|
/// Sets the worker's state to `state`, news its director has not been told,
/// from any state among `from`.
fn Crew::news(
  self : Crew,
  id : Int64,
  state : String,
  from~ : String = "state = 'working'",
) -> Unit raise {
  self.set(id, "state = ?, told = 0", [Text(state)], when=from) |> ignore
}

///|
/// Opens a pane on `picked` with `prompt` for the worker, which is `starting`,
/// and puts it to work there. One at a time for a director, so workers
/// started at once share a tab. Answers whether it is at work: one stopped or
/// reported meanwhile stays so, the new pane closed.
async fn Crew::launch(
  self : Crew,
  worker : Worker,
  picked : Pick,
  prompt : String,
) -> Bool {
  let argv = picked.engine.argv(model=picked.model, prompt~)
  let argv = match picked.account {
    Some(account) => ["stablehand", "run", "--account", account, "--", ..argv]
    None => argv
  }
  while !self.lock() {
    @async.sleep(50)
  }
  defer self.unlock()
  let panes = self
    .mine()
    .filter(w => w.crew == worker.crew && w.state != "stopped")
    .map(w => w.block)
  let block = open_pane(panes, worker.dir, worker.crew, worker.name, argv)
  let working = self.set(
    worker.id,
    "state = 'working', told = 0, block = ?, engine = ?, model = ?, account = ?, nudged = 0, idle_since = NULL, presses = 0, started_at = ?",
    [
      Text(block),
      Text(picked.engine.name()),
      nullable(picked.model),
      nullable(picked.account),
      Int64(now()),
    ],
    when="state = 'starting'",
  )
  if !working {
    close_pane(block)
  }
  working
}

///|
/// Takes the right to open a pane, if no one has it: for 15 s at most, so
/// one killed with it holds up no one for long.
fn Crew::lock(self : Crew) -> Bool raise {
  let name = "tab:\{self.director}"
  let (held, _) = self.store.write(dry_run=false, tx => {
    tx.execute("DELETE FROM locks WHERE until < ?", [Int64(now())])
    let free = tx
      .query("SELECT 1 FROM locks WHERE name = ?", [Text(name)])
      .is_empty()
    if free {
      tx.execute("INSERT INTO locks VALUES (?, ?)", [
        Text(name),
        Int64(now() + 15000L),
      ])
    }
    free
  })
  held
}

///|
/// Lets the next pane open.
fn Crew::unlock(self : Crew) -> Unit {
  (self.store.write(dry_run=false, tx => {
    tx.execute("DELETE FROM locks WHERE name = ?", [
      Text("tab:\{self.director}"),
    ])
  })
  |> ignore) catch {
    // It ends by itself.
    _ => ()
  }
}

///|
/// The line a worker runs `verb` by: this very binary, on this very store.
fn Crew::line(self : Crew, verb : String, id : Int64) -> String {
  let binary = @env.args()[0]
  let binary = if binary.contains("/") { binary } else { @core.binary }
  "\{binary} \{verb} \{id} --db '\{self.db}'"
}

///|
/// What a worker is told: its task, whose files are whose, and the rules
/// that keep a crew in one directory fast.
fn Crew::brief(self : Crew, worker : Worker, others : Array[Worker]) -> String {
  let files = if worker.files.is_empty() {
    "whatever the task needs"
  } else {
    worker.files.join(", ")
  }
  let others = others.map(w => {
    let files = if w.files.is_empty() { "" } else { " (\{w.files.join(", ")})" }
    "\{w.name}\{files}"
  })
  let others = if others.is_empty() { "none now" } else { others.join("; ") }
  (
    $|You are the worker "\{worker.name}" (\{worker.id}) of a crew. The director, another AI, gave you this task and waits for your report.
    $|
    $|TASK
    $|\{worker.task}
    $|
    $|YOUR FILES: \{files}
    $|OTHER WORKERS, editing this same directory right now: \{others}
    $|
    $|RULES, all of them for speed
    $|- Run only the tests of what you changed. Never the full suite, never a gate, lint-all or release build: the director runs those once at the end.
    $|- An error in a file you did not touch is another worker's half-done edit. Do not fix it, do not wait for it: finish yours, and say so in your report.
    $|- No git command that writes: no commit, stash, checkout, reset, branch or push. Delete nothing outside your task.
    $|- Do not ask for confirmation. Choose the sensible option and say which you chose.
    $|
    $|WHEN FINISHED, you must run this, with a few lines in place of the dots (what you changed, what you tested, what is left), then stop:
    $|\{self.line("done", worker.id)} --result-file - <<'REPORT'
    $|...
    $|REPORT
    $|Only if you cannot go on without the director's decision, run this instead, then stop:
    $|\{self.line("ask", worker.id)} --question-file - <<'REPORT'
    $|...
    $|REPORT
  )
}

///|
/// `start`: a worker in a pane of its own, at work before this answers.
async fn Crew::start(
  self : Crew,
  crew~ : String,
  name~ : String,
  task~ : String,
  engine~ : String?,
  model~ : String?,
  files~ : Array[String],
  dir~ : String?,
) -> @core.Answer {
  let engine = match engine {
    None => None
    Some(name) => @crew.Engine::parse(name)
  }
  let dir = @fs.realpath(dir.unwrap_or(".")) catch {
    error =>
      raise Refuse(
        Usage,
        message="`--dir` is no directory: \{error}",
        fix="give one that is there",
      )
  }
  let picked = pick(engine, model)
  let others = self
    .mine()
    .filter(w => w.dir == dir && !(w.state is ("done" | "stopped" | "exited")))
  let warnings = []
  for other in others {
    for file in @crew.overlap(files, other.files) {
      warnings.push(
        Json::string(
          "`\{file}` is also worker \{other.id}'s (\{other.name}): both may edit it",
        ),
      )
    }
  }
  let (id, _) = self.store.write(dry_run=false, tx => {
    tx.execute(
      "INSERT INTO workers (director, crew, name, engine, model, account, dir, block, files, task, state, started_at) " +
      "VALUES (?, ?, ?, ?, ?, ?, ?, '', ?, ?, 'starting', ?)",
      [
        Text(self.director),
        Text(crew),
        Text(name),
        Text(picked.engine.name()),
        nullable(picked.model),
        nullable(picked.account),
        Text(dir),
        Text(ToJson::to_json(files).stringify()),
        Text(task),
        Int64(now()),
      ],
    )
    let row = tx.query(
        "SELECT \{columns} FROM workers WHERE id = last_insert_rowid()",
        [],
      )[0]
    let worker = worker_of(row)
    tx.change(
      kind="worker",
      id=worker.id.to_string(),
      from=None,
      to=Some(worker.json()),
    )
    worker.id
  })
  let worker = self.get(id)
  {
    errdefer self.set(id, "state = 'stopped'", [], when="state = 'starting'")
      |> ignore
    self.launch(worker, picked, self.brief(worker, others)) |> ignore
  }
  self.settle(id)
  let json = self.get(id).fields()
  json["warnings"] = Json::array(warnings)
  said(Json::object(json))
}

///|
/// Sees the worker `id` past what its engine asks as it starts, until it is
/// at work: 20 s at most.
async fn Crew::settle(self : Crew, id : Int64) -> Unit {
  let until = now() + 20000L
  while now() < until {
    let worker = self.get(id)
    if worker.state != "working" || rex_state(worker) is Some("working") {
      return
    }
    self.tend(worker)
    @async.sleep(400)
  }
}

///|
/// What the engine in the worker's pane says it does; `None` when it says
/// nothing.
async fn rex_state(worker : Worker) -> String? {
  match call(worker.block, "program_status") {
    Some(json) => @crew.status(json)
    None => None
  }
}

///|
/// How long an engine sits idle with no report before it is nudged, in ms.
const GRACE : Int64 = 4000

///|
/// How long an engine may say nothing of itself before its director is
/// told, in ms.
const MUTE : Int64 = 30000

///|
/// Looks at the worker's pane once and does what it needs: answers a dialog
/// it knows, nudges an engine that stopped with no report, hands the task to
/// another engine at a limit; else records the news for its director.
async fn Crew::tend(self : Crew, worker : Worker) -> Unit {
  let id = worker.id
  // The process that was opening its pane was killed.
  if worker.state == "starting" && now() - worker.started_at > MUTE {
    self.news(id, "exited", from="state = 'starting'")
    return
  }
  guard worker.state
    is ("working" | "asking" | "blocked" | "silent" | "limited") else {
    return
  }
  let live = "state IN ('working', 'asking', 'blocked', 'silent', 'limited')"
  guard call(worker.block, "program_status") is Some(status) else {
    self.news(id, "exited", from=live)
    return
  }
  if call(worker.block, "process") is Some(process) &&
    field(process, "last_exit") is Some(Object(_)) {
    self.news(id, "exited", from=live)
    return
  }
  match @crew.status(status) {
    Some("working") => {
      // A person answered in the pane, or the engine went on by itself.
      self.set(
        id,
        "state = 'working', told = 0, idle_since = NULL",
        [],
        when="state IN ('blocked', 'silent', 'limited') OR (state = 'working' AND idle_since IS NOT NULL)",
      )
      |> ignore
      return
    }
    _ if worker.state != "working" => return
    said => {
      let shown = screen(worker.block)
      if @crew.dialog(shown) is Some(dialog) {
        self.answer(worker, dialog)
        return
      }
      if said is Some("blocked") {
        self.news(id, "blocked")
        return
      }
      if said is None {
        if now() - worker.started_at > MUTE {
          self.news(id, "blocked")
        }
        return
      }
      if @crew.limited(shown) {
        self.hand_over(worker)
        return
      }
    }
  }
  guard worker.idle_since is Some(since) else {
    self.set(
      id,
      "idle_since = ?",
      [Int64(now())],
      when="state = 'working' AND idle_since IS NULL",
    )
    |> ignore
    return
  }
  if now() - since < GRACE {
    return
  }
  if worker.nudged {
    self.news(id, "silent", from="state = 'working' AND idle_since = \{since}")
  } else if self.set(
      id,
      "nudged = 1, idle_since = NULL",
      [],
      when="state = 'working' AND nudged = 0 AND idle_since = \{since}",
    ) {
    paste(
      worker.block,
      (
        $|You stopped without a report, and the director waits for it. If the task is finished, run:
        $|\{self.line("done", id)} --result-file - <<'REPORT'
        $|...
        $|REPORT
        $|If it is not, go on until it is, then run that. Needing a decision, run `\{self.line("ask", id)} --question "…"`.
      ),
    )
  }
}

///|
/// How long an engine has to take the keys that answer its dialog, in ms.
const REDRAW : Int64 = 2000

///|
/// Answers the dialog the worker's pane shows. Of several commands that see
/// it, one presses its keys, and not again until the screen had time to
/// change; a dialog that stays is news.
async fn Crew::answer(
  self : Crew,
  worker : Worker,
  dialog : @crew.Dialog,
) -> Unit {
  if worker.presses >= 5 {
    self.news(worker.id, "blocked")
  } else if self.set(
      worker.id,
      "pressed_at = ?, presses = presses + 1",
      [Int64(now())],
      when="pressed_at < \{now() - REDRAW}",
    ) {
    press(worker.block, dialog.keys)
  }
}

///|
/// Tends each of `workers` at once. One whose pane goes away meanwhile stops
/// no other: the next look finds it gone.
async fn Crew::tend_all(self : Crew, workers : Array[Worker]) -> Unit {
  @async.with_task_group(group => {
    for worker in workers {
      group.spawn_bg(() => {
        self.tend(worker) catch {
          error => if @async.is_being_cancelled() { raise error }
        }
      })
    }
  })
}

///|
/// Hands the worker's task to the next engine with quota, in a new pane:
/// its own account is booked at its limit first. With none left, `limited`.
async fn Crew::hand_over(self : Crew, worker : Worker) -> Unit {
  let id = worker.id
  guard worker.account is Some(account) else {
    self.news(id, "limited")
    return
  }
  // One of those that see the limit at once hands over.
  guard self.set(
    id,
    "state = 'starting', started_at = ?",
    [Int64(now())],
    when="state = 'working'",
  ) else {
    return
  }
  book_limit(account)
  let picked = Some(pick(None, None)) catch { _ => None }
  guard picked is Some(picked) && picked.account != Some(account) else {
    self.news(id, "limited", from="state = 'starting'")
    return
  }
  let others = self
    .mine()
    .filter(w => w.id != id && w.dir == worker.dir && w.state == "working")
  let brief = self.brief(worker, others) +
    "\n\nAnother AI began this task and ran out of quota. Its edits are in the directory: read `git diff` of your files first, and go on from there."
  let working = self.launch(worker, picked, brief) catch {
    _ => {
      self.news(id, "limited", from="state = 'starting'")
      return
    }
  }
  if working {
    close_pane(worker.block)
  }
}

///|
/// `wait`: tends the workers named, or all of this director's, each second
/// until one has news it was not told; with `all`, until none works or one
/// needs it.
async fn Crew::wait(
  self : Crew,
  names : Array[String],
  all~ : Bool,
  timeout~ : Int32?,
) -> @core.Answer {
  let ids = names.map(name => self.find(name).id)
  let started = now()
  for ;; {
    let watched = self.mine().filter(w => ids.is_empty() || ids.contains(w.id))
    self.tend_all(watched)
    let timed_out = timeout is Some(seconds) &&
      now() - started >= seconds.to_int64() * 1000L
    if self.news_of(ids, all~, timed_out~) is Some((events, working)) {
      let timed_out = events.is_empty() && !working.is_empty()
      let json : Json = {
        "events": Json::array(events.map(w => w.json())),
        "working": Json::array(working.map(w => w.json())),
        "timed_out": Json::boolean(timed_out),
      }
      return if timed_out {
        TimedOut(json=json.stringify())
      } else {
        said(json)
      }
    }
    @async.sleep(700)
  }
}

///|
/// The workers `ids` (none: all of this director's) with news not told yet,
/// told now, and those at work, as one moment of the store; `None` when a
/// `wait` has nothing to answer yet, and nothing is told.
fn Crew::news_of(
  self : Crew,
  ids : Array[Int64],
  all~ : Bool,
  timed_out~ : Bool,
) -> (Array[Worker], Array[Worker])? raise {
  let (news, _) = self.store.write(dry_run=false, tx => {
    let read = more => {
      tx
      .query(
        "SELECT \{columns} FROM workers WHERE director = ? AND \{more} ORDER BY id",
        [Text(self.director)],
      )
      .map(worker_of)
      .filter(w => ids.is_empty() || ids.contains(w.id))
    }
    let working = read("state IN ('working', 'starting')")
    let events = read(
      "told = 0 AND state NOT IN ('working', 'starting', 'stopped')",
    )
    let needs = events.any(w => !(w.state is ("done" | "exited")))
    let due = working.is_empty() ||
      timed_out ||
      needs ||
      (!all && !events.is_empty())
    guard due else { return None }
    for worker in events {
      tx.execute("UPDATE workers SET told = 1 WHERE id = ?", [Int64(worker.id)])
    }
    Some((events, working))
  })
  news
}

///|
/// `tell`: types `text` in the worker's pane; it is at work again.
async fn Crew::tell(self : Crew, name : String, text : String) -> @core.Answer {
  let id = self.find(name).id
  let worker = self.ready(id)
  // Before the text is typed, so a quick report is not overwritten.
  let set = self.set(
    id,
    "state = 'working', result = NULL, told = 0, nudged = 0, idle_since = NULL",
    [],
    when="state NOT IN ('starting', 'stopped', 'exited')",
  )
  guard set else { raise gone(self.get(id)) }
  paste(
    worker.block,
    "\{text}\n\n(From the director. The same rules hold; when finished, report again with `\{self.line("done", id)} --result-file -`.)",
  )
  said(self.get(id).json())
}

///|
/// The refusal of a worker whose pane is gone.
fn gone(worker : Worker) -> Error {
  Refuse(
    NoWorker,
    message="worker \{worker.id} (\{worker.name}) is \{worker.state}: its pane is gone",
    fix="`\{@core.binary} start` a new one with the task",
  )
}

///|
/// The worker `id` once its pane takes text: it has one, and it shows no
/// dialog, which would take the text for its answer. Those known are
/// answered; 30 s at most.
async fn Crew::ready(self : Crew, id : Int64) -> Worker {
  let until = now() + 30000L
  for ;; {
    let worker = self.get(id)
    if worker.state is ("stopped" | "exited") {
      raise gone(worker)
    }
    if worker.state != "starting" {
      match @crew.dialog(screen(worker.block)) {
        None => return worker
        Some(dialog) => self.answer(worker, dialog)
      }
    }
    if now() > until {
      raise Refuse(
        NoRex,
        message="worker \{id} (\{worker.name}) takes no text: it is \{worker.state}, or shows a dialog",
        fix="read `\{@core.binary} show \{id}`, and answer its pane with `rex send-key`",
      )
    }
    @async.sleep(300)
  }
}

///|
/// `done` and `ask`, run by the worker: its report, news for its director.
fn Crew::report(
  self : Crew,
  name : String,
  state : String,
  text : String,
) -> @core.Answer raise {
  let worker = self.find(name)
  let set = self.set(
    worker.id,
    "state = ?, result = ?, told = 0",
    [Text(state), Text(text)],
    when="state != 'stopped'",
  )
  guard set else { raise gone(worker) }
  said(self.get(worker.id).json())
}

///|
/// `stop`: closes the panes of the workers named, or of all.
async fn Crew::stop(
  self : Crew,
  names : Array[String],
  all~ : Bool,
) -> @core.Answer {
  if names.is_empty() != all {
    raise Refuse(
      Usage,
      message="name the workers to stop, or give `--all`",
      fix="`\{@core.binary} list` lists them",
    )
  }
  let workers = if all {
    self.mine()
  } else {
    names.map(name => self.find(name))
  }
  let stopped = []
  for worker in workers {
    if worker.state != "stopped" {
      close_pane(worker.block)
      self.set(worker.id, "state = 'stopped'", []) |> ignore
      stopped.push(Json::string(worker.id.to_string()))
    }
  }
  said({ "stopped": Json::array(stopped) })
}
