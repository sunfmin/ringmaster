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
  engine : @crew.Engine?
  model : String?
  account : String?
  dir : String
  block : String
  files : Array[String]
  task : String
  state : String
  result : String?
  reported_at : Int64?
  nudged : Bool
  idle_since : Int64?
  started_at : Int64
  presses : Int32
  wish : Array[@crew.Choice]
  kind : String
  roles : Array[String]
  prompt : String?
}

///|
/// The columns `worker_of` reads, in its order.
let columns : String = "id, name, engine, model, account, dir, block, files, task, state, result, nudged, idle_since, started_at, crew, presses, wish, kind, reported_at, roles, prompt"

///|
fn worker_of(row : @moondb.Row) -> Worker raise {
  let maybe = i => if row.is_null(i) { None } else { Some(row.text(i)) }
  let time = i => if row.is_null(i) { None } else { Some(row.int64(i)) }
  {
    id: row.int64(0),
    crew: row.text(14),
    presses: row.int(15),
    kind: row.text(17),
    prompt: maybe(20),
    roles: row
    .text(19)
    .split(",")
    .filter(role => role != "")
    .map(role => role.to_owned())
    .collect(),
    wish: row
    .text(16)
    .split(",")
    .filter_map(choice => @crew.Choice::parse(choice.to_owned()))
    .collect(),
    name: row.text(1),
    engine: @crew.Engine::parse(row.text(2)),
    model: maybe(3),
    account: maybe(4),
    dir: row.text(5),
    block: row.text(6),
    files: @json.from_json(@json.parse(row.text(7))),
    task: row.text(8),
    state: row.text(9),
    result: maybe(10),
    reported_at: time(18),
    nudged: row.int(11) == 1,
    idle_since: time(12),
    started_at: row.int64(13),
  }
}

///|
/// The worker's fields, as every command answers them.
fn Worker::fields(self : Worker) -> Map[String, Json] {
  let maybe = (text : String?) => text.map(Json::string).unwrap_or(Json::null())
  {
    "worker": Json::string(self.id.to_string()),
    "crew": Json::string(self.crew),
    "name": Json::string(self.name),
    "engine": maybe(self.engine.map(engine => engine.name())),
    "model": maybe(self.model),
    "account": maybe(self.account),
    "dir": Json::string(self.dir),
    "block": Json::string(self.block),
    "files": Json::array(self.files.map(file => Json::string(file))),
    "state": Json::string(self.state),
    "kind": Json::string(self.kind),
    "roles": Json::array(self.roles.map(role => Json::string(role))),
    "result": maybe(self.result),
    "reported_at": self.reported_at
    .map(at => Json::number(at.to_double()))
    .unwrap_or(Json::null()),
    "engines": Json::array(self.wish.map(choice => Json::string(choice.text()))),
  }
}

///|
fn Worker::json(self : Worker) -> Json {
  Json::object(self.fields())
}

///|
/// The worker as every command answers it; of a queued one also what it
/// waits for.
fn Crew::json(self : Crew, worker : Worker) -> Json raise {
  let json = worker.fields()
  if worker.state == "done" && worker.reported_at is Some(at) {
    let age = (now() - at).max(0L) / 1000L
    json["report_age_seconds"] = Json::number(age.to_double())
  }
  if worker.state == "queued" {
    let needs = self.needs(worker.id).filter(need => need.state != "done")
    json["waits_for"] = Json::array(
      needs.map(need => Json::string("\{need.name} (\{need.state})")),
    )
    json["needs"] = Json::array(
      needs.map(need => {
        "worker": Json::string(need.id.to_string()),
        "name": Json::string(need.name),
        "state": Json::string(need.state),
        "dir": Json::string(need.dir),
      }),
    )
  }
  Json::object(json)
}

///|
/// The workers that must be done before `id` starts.
fn Crew::needs(self : Crew, id : Int64) -> Array[Worker] raise {
  self.store.read(tx => {
    tx
    .query(
      "SELECT \{columns} FROM workers WHERE id IN (SELECT need FROM needs WHERE worker = ?) ORDER BY id",
      [Int64(id)],
    )
    .map(worker_of)
  })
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
/// This director's workers in one snapshot, oldest first.
fn Crew::workers(
  self : Crew,
  tx : @db.Tx,
  when : String,
) -> Array[Worker] raise {
  tx
  .query(
    "SELECT \{columns} FROM workers WHERE director = ? AND (\{when}) ORDER BY id",
    [Text(self.director)],
  )
  .map(worker_of)
}

///|
fn Crew::mine(self : Crew, when~ : String = "1") -> Array[Worker] raise {
  self.store.read(tx => self.workers(tx, when))
}

///|
/// The worker `id`, whoever directs it.
fn Crew::get(self : Crew, id : Int64) -> Worker raise {
  let rows = self.store.read(tx => {
    tx.query("SELECT \{columns} FROM workers WHERE id = ?", [Int64(id)])
  })
  guard rows is [row, ..] else { raise self.no_worker(id.to_string()) }
  worker_of(row)
}

///|
fn Crew::no_worker(self : Crew, name : String) -> Error {
  Refuse(
    NoWorker,
    message="no worker `\{name}`",
    fix="see `\{self.command("list --all")}`",
  )
}

///|
/// The worker `name` names: an id, or this director's of that name, the one
/// that is active, else the latest. A name that fits several active ones, or
/// none active and those that ended in several directories, is refused: a
/// wrong guess would land in another repository.
fn Crew::find(self : Crew, name : String) -> Worker raise {
  let id = Some(@string.parse_int64(name)) catch { _ => None }
  if id is Some(id) {
    return self.get(id)
  }
  let named = self.mine().filter(w => w.name == name)
  let open = self.mine(when=active).filter(w => w.name == name)
  let fit = if open.is_empty() && named.any(w => w.dir != named[0].dir) {
    named
  } else {
    open
  }
  if fit is [_, _, ..] {
    let ids = fit.map(w => "`\{w.id}`").join(" or ")
    let those = fit.map(w => "\{w.id} (crew `\{w.crew}`, in \{w.dir})")
    raise Refuse(
      Usage,
      message="`\{name}` fits \{fit.length()} of your workers: \{those.join(", ")}",
      fix="give the id of the one you mean, \{ids}, for the name",
    )
  }
  guard [..named, ..open].last() is Some(worker) else {
    raise self.no_worker(name)
  }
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
  args~ : Array[@moondb.Value] = [],
) -> Bool raise {
  let (held, _) = self.store.write(dry_run=false, tx => {
    change(tx, id, sets, params, when~, args~)
  })
  held
}

///|
/// `Crew::set` in a transaction that writes more.
fn change(
  tx : @db.Tx,
  id : Int64,
  sets : String,
  params : Array[@moondb.Value],
  when~ : String,
  args~ : Array[@moondb.Value] = [],
) -> Bool raise {
  let read = "SELECT \{columns} FROM workers WHERE id = ?"
  guard tx.query("\{read} AND (\{when})", [Int64(id), ..args]) is [row, ..] else {
    return false
  }
  let before = worker_of(row)
  tx.execute("UPDATE workers SET \{sets} WHERE id = ?", [..params, Int64(id)])
  let after = worker_of(tx.query(read, [Int64(id)])[0])
  clock(tx, id, before.state, after.state)
  tx.change(
    kind="worker",
    id=id.to_string(),
    from=Some(before.json()),
    to=Some(after.json()),
  )
  true
}

///|
/// Makes the worker `id` wait for those of `after`.
fn need(tx : @db.Tx, id : Int64, after : Array[Int64]) -> Unit raise {
  for need in after {
    tx.execute("INSERT OR IGNORE INTO needs VALUES (?, ?)", [
      Int64(id),
      Int64(need),
    ])
  }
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
/// and answers its tab name if the new pane was kept.
async fn Crew::launch(
  self : Crew,
  worker : Worker,
  picked : Pick,
  prompt : String,
) -> String? {
  let (_, key) = self.open_run(worker, picked)
  let prompt = "\{@crew.opening(key)} \{prompt}"
  let (argv, untyped) = picked.engine.argv(model=picked.model, prompt~)
  let argv = match picked.account {
    Some(account) => ["stablehand", "run", "--account", account, "--", ..argv]
    None => argv
  }
  // Hold the lock from reading the layout through recording the pane.
  // It survives a slow Rex and the OS releases it if this process dies.
  let lock = @fs.open(
    "\{@fs.realpath(self.db)}.tabs.lock",
    mode=ReadWrite,
    create_mode=OpenOrCreate,
  )
  defer lock.close()
  while !lock.try_lock(Exclusive) {
    @async.sleep(50)
  }
  let panes = self
    .mine(when="state != 'stopped' AND block != ''")
    .filter(w => w.crew == worker.crew)
    .map(w => w.block)
  let (block, tab) = open_pane(panes, worker, argv)
  // The worker may already have reported from this pane. Preserve both
  // its report and whether the director has read it.
  let kept = self.set(
    worker.id,
    "state = CASE WHEN state = 'starting' THEN 'working' ELSE state END, told = CASE WHEN state = 'starting' THEN 0 ELSE told END, " +
    "block = ?, engine = ?, model = ?, account = ?, nudged = 0, idle_since = NULL, presses = 0, prompt = ?, started_at = ?",
    [
      Text(block),
      Text(picked.engine.name()),
      nullable(picked.model),
      nullable(picked.account),
      nullable(untyped),
      Int64(now()),
    ],
    when="state = 'starting' OR (block = ? AND state IN ('done', 'asking', 'working'))",
    args=[Text(block)],
  )
  if !kept {
    close_pane(block)
    return None
  }
  Some(tab)
}

///|
/// The line a worker runs `verb` by: this very binary, on this very store.
fn Crew::line(self : Crew, verb : String, id : Int64) -> String {
  let binary = @env.args()[0]
  let binary = if binary.contains("/") { binary } else { @core.binary }
  "\{binary} \{verb} \{id} --db \{quoted(self.db)}"
}

///|
/// `args` as a line the director can run word for word, on this store.
fn Crew::command(self : Crew, args : String) -> String {
  "\{@core.binary} \{args}\{store_option(self.db)}"
}

///|
/// What a printed command needs after it to open the store at `db`: nothing
/// for the default one. A `RINGMASTER_DB` set for one command will be gone
/// when the next is run, so with it set the store is named.
pub fn store_option(db : String) -> String {
  let env = @env.get_env_vars()
  if env.contains("RINGMASTER_DB") ||
    db != @db.path("", name=@core.binary, env~) {
    " --db \{quoted(db)}"
  } else {
    ""
  }
}

///|
/// The path as one word of a shell line.
fn quoted(path : String) -> String {
  "'" + path.replace_all(old="'", new="'\\''") + "'"
}

///|
/// The line that tells the worker the files it is mainly responsible for.
fn Worker::theirs(self : Worker) -> String {
  let files = if self.files.is_empty() {
    "whatever the task needs"
  } else {
    self.files.join(", ")
  }
  "MAINLY YOURS, no fence: \{files}"
}

///|
/// What a worker is told: its task, who is mainly on which files, and the rules
/// that keep a crew in one directory fast.
async fn Crew::brief(self : Crew, worker : Worker) -> String {
  // An edit may have come since `worker` was read.
  let { task, files, roles, .. } = self.get(worker.id)
  let worker = { ..worker, task, files, roles, }
  let others = self.beside(worker.id, worker.dir)
  let others = others.map(w => {
    let files = if w.files.is_empty() { "" } else { " (\{w.files.join(", ")})" }
    "\{w.name}\{files}"
  })
  let others = if others.is_empty() { "none now" } else { others.join("; ") }
  let before = self
    .needs(worker.id)
    .map(need => {
      let place = if need.dir == worker.dir { "" } else { " in \{need.dir}" }
      "\n\nDONE BEFORE YOU, by \"\{need.name}\"\{place}, its report:\n\{need.result.unwrap_or("")}"
    })
    .join("")
  // It ran before: at a limit, or it is tried again.
  let before = if worker.block == "" && worker.started_at == 0L {
    before
  } else {
    before +
    "\n\nAnother AI began this task and could not finish it. Its edits are in the directory, some perhaps committed: read `git log` and `git diff` of your files first, and go on from there."
  }
  (
    $|you are the worker "\{worker.name}" (\{worker.id}) of a crew. The director, another AI, gave you this task and waits for your report.
    $|
    $|TASK
    $|\{worker.task}\{before}\{self.under(worker)}
    $|
    $|\{worker.theirs()}
    $|OTHER WORKERS, editing this same directory right now: \{others}
    $|
    $|RULES, all of them for speed
    $|- Any worker may edit any file its task needs. Make small exact edits, and reread the lines right before each. Never overwrite, restore or reformat a whole file.
    $|- Fit in with another's edit that meets yours; ask the director only when the two contradict.
    $|- Run only the tests of what you changed. Never the full suite, never a gate, lint-all or release build: the director runs those.
    $|- A build error in another's lines is a half-done edit. Do not fix it: wait a minute and try once more, then finish yours, and say so in your report.
    $|- Edit in this directory, \{worker.dir}, where all the crew does: make no worktree, clone or copy of it to work in, though the task says to.
    $|- Delete nothing outside your task.
    $|- Do not ask for confirmation. Choose the sensible option and say which you chose.
    $|
    $|GIT. If the directory is in a git repository, commit your own work whenever a piece builds and its own tests pass, and at the end; no need to split commits.
    $|- Name the files: `git add <new files>`, then `git commit -m "…" -- <files>`. Never `git add -A`, `git add .` or `commit -a`. Leave out what a build or a gate generates.
    $|- A file that also holds another's edits is committed whole: say in the message and in your report whose edits went in, and what they still need to build.
    $|- `index.lock` held: wait some seconds and try again, never delete it.
    $|- Never push, switch or make a branch, stash, reset, restore, rebase or amend.
    $|
    $|WHEN FINISHED, you must run this, with a few lines in place of the dots (what you changed, the hashes of your commits, what you tested, what is left), then stop:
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
/// The workers that edit `dir` now, but for `id`.
fn Crew::beside(self : Crew, id : Int64, dir : String) -> Array[Worker] raise {
  self
  .mine()
  .filter(w => {
    w.id != id &&
    w.dir == dir &&
    !(w.state is ("queued" | "done" | "stopped" | "exited"))
  })
}

///|
/// The choices `--engine` gave, in their order.
fn choices(engines : Array[String]) -> Array[@crew.Choice] raise {
  engines.map(text => {
    guard @crew.Choice::parse(text) is Some(choice) else {
      raise Refuse(
        Usage,
        message="no engine `\{text}`",
        fix="give `codex`, `agy`, `claude` or `kimi`, with a model if you like: `claude/opus`",
      )
    }
    choice
  })
}

///|
/// The choices as the store keeps them.
fn kept(wish : Array[@crew.Choice]) -> @moondb.Value {
  Text(wish.map(choice => choice.text()).join(","))
}

///|
/// The directory `dir` names, this one when none, whole.
async fn directory(dir : String?) -> String {
  @fs.realpath(dir.unwrap_or(".")) catch {
    error =>
      raise Refuse(
        Usage,
        message="`--dir` is no directory: \{error}",
        fix="give one that is there",
      )
  }
}

///|
/// Queues `task` in `dir` after the workers `after`; answers its id.
fn Crew::insert(
  self : Crew,
  tx : @db.Tx,
  crew : String,
  dir : String,
  task : @crew.Planned,
  after : Array[Int64],
) -> Int64 raise {
  tx.execute(
    "INSERT INTO workers (director, crew, name, engine, wish, dir, block, files, task, kind, roles, created_at, state, started_at) " +
    "VALUES (?, ?, ?, '', ?, ?, '', ?, ?, ?, ?, ?, 'queued', 0)",
    [
      Text(self.director),
      Text(crew),
      Text(task.name),
      kept(task.engines),
      Text(dir),
      Text(ToJson::to_json(task.files).stringify()),
      Text(task.task),
      Text(task.kind),
      Text(task.roles.join(",")),
      Int64(now()),
    ],
  )
  let worker = worker_of(
    tx.query("SELECT \{columns} FROM workers WHERE id = last_insert_rowid()", [])[0],
  )
  tx.change(
    kind="worker",
    id=worker.id.to_string(),
    from=None,
    to=Some(worker.json()),
  )
  need(tx, worker.id, after)
  worker.id
}

///|
/// Holds of a queued worker all of whose needs are done.
let ready : String = "state = 'queued' AND NOT EXISTS (SELECT 1 FROM needs JOIN workers AS n ON n.id = needs.need WHERE needs.worker = workers.id AND n.state != 'done')"

///|
/// Start just this worker if all its dependencies are done.
async fn Crew::start_ready(self : Crew, id : Int64) -> String? {
  guard self.mine(when="\{ready} AND id = \{id}") is [worker] else {
    return None
  }
  let tab = self.begin(worker)
  self.settle(id)
  tab
}

///|
/// Starts the queued `worker`, unless another command did. Refused, it is
/// queued still, when none of its engines has quota.
async fn Crew::begin(self : Crew, worker : Worker) -> String? {
  let picked = self.pick(worker.wish)
  guard self.set(
    worker.id,
    "state = 'starting', started_at = ?",
    [Int64(now())],
    when=ready,
  ) else {
    return None
  }
  errdefer self.news(worker.id, "exited", from="state = 'starting'")
  // An edit while it was picked may have named other engines: again, then.
  if self.get(worker.id).wish != worker.wish {
    self.set(worker.id, "state = 'queued', started_at = ?", [
      Int64(worker.started_at),
    ])
    |> ignore
    return self.begin(self.get(worker.id))
  }
  self.launch(worker, picked, self.brief(worker))
}

///|
/// Starts every worker that can start now. Answers why one of them could
/// not, for want of quota.
async fn Crew::advance(self : Crew) -> Error? {
  let mut short : Error? = None
  for worker in self.mine(when=ready) {
    (self.begin(worker) |> ignore) catch {
      Refuse(NoEngine, ..) as error => short = Some(error)
      error => if @async.is_being_cancelled() { raise error }
    }
  }
  short
}

///|
/// Sees each of `ids` that started past its engine's dialogs.
async fn Crew::settle_all(self : Crew, ids : Array[Int64]) -> Unit {
  @async.with_task_group(group => {
    for id in ids {
      group.spawn_bg(() => self.settle(id))
    }
  })
}

///|
/// `start`: a worker in a pane of its own, at work before this answers, or
/// queued when one it comes after is not done.
async fn Crew::start(
  self : Crew,
  crew : String,
  task : @crew.Planned,
  dir : String?,
) -> @core.Answer {
  let dir = directory(dir)
  let after = task.after.map(name => self.find(name).id)
  if unknown_roles(task.roles) is Some(refused) {
    return refused
  }
  let id = self.enter(placing=true, tx => {
    self.insert(tx, crew, dir, task, after)
  })
  let warnings = self.shared(self.get(id))
  let tab = {
    errdefer self.set(id, "state = 'stopped'", []) |> ignore
    self.start_ready(id)
  }
  self.warned(id, warnings, tab?)
}

///|
/// `plan`: queues the tasks `text` states, all or none, and starts those
/// that wait for nothing.
async fn Crew::plan(
  self : Crew,
  crew : String,
  text : String,
  dir : String?,
) -> @core.Answer {
  let dir = directory(dir)
  let known = self.mine(when="state != 'stopped'").map(w => w.name)
  let plan = match @crew.parse_plan(text, known) {
    Ok(plan) => plan
    Err(faults) =>
      return Refused(
        error="the plan has \{faults.length()} faults: nothing is queued",
        faults=FixedArray::from_array(
          faults.map(fault => {
            code: Usage,
            message: fault,
            fix: "mend the plan, and queue it whole again",
          }),
        ),
      )
  }
  if unknown_roles(plan.map(task => task.roles).flatten()) is Some(refused) {
    return refused
  }
  let names = plan.map(task => task.name)
  // Those queued before, by the names the plan calls them.
  let earlier : Map[String, Int64] = Map([])
  for task in plan {
    for name in task.after {
      if !names.contains(name) {
        earlier[name] = self.find(name).id
      }
    }
  }
  let ids = self.enter(placing=true, tx => {
    let ids = plan.map(task => self.insert(tx, crew, dir, task, []))
    for i, task in plan {
      for name in task.after {
        let first = names
          .search(name)
          .map(j => ids[j])
          .unwrap_or_else(() => earlier[name])
        need(tx, ids[i], [first])
      }
    }
    ids
  })
  let warnings = @crew.clashes(plan)
  if self.advance() is Some(Refuse(_, message~, ..)) {
    warnings.push(message)
  }
  self.settle_all(ids)
  said({
    "workers": Json::array(ids.map(id => self.json(self.get(id)))),
    "warnings": Json::array(warnings.map(warning => Json::string(warning))),
  })
}

///|
/// `retry`: the task of a worker that cannot go on, queued again for a new
/// one, on `engines` when any is named.
async fn Crew::retry(
  self : Crew,
  name : String,
  engines : Array[String],
) -> @core.Answer {
  let worker = self.find(name)
  let id = worker.id
  let wish = choices(engines)
  let set = self.enter(tx => {
    change(
      tx,
      id,
      "state = 'queued', wish = COALESCE(?, wish), engine = '', model = NULL, account = NULL, block = '', result = NULL, told = 0, nudged = 0, idle_since = NULL",
      [if wish.is_empty() { Null } else { kept(wish) }],
      when="state IN ('exited', 'stopped', 'limited', 'silent', 'blocked')",
    )
  })
  guard set else {
    raise Refuse(
      Usage,
      message="\{@crew.say(self.json(worker))}. There is nothing to try again.",
      fix=self.steps(worker),
    )
  }
  self.measure(id)
  close_pane(worker.block)
  self.start_ready(id) |> ignore
  said(self.json(self.get(id)))
}

///|
/// `take`: this pane directs the crew from now, all of it or none.
async fn Crew::take(self : Crew, crew : String) -> @core.Answer {
  let taken = self.enter(tx => {
    let ids = tx
      .query("SELECT id FROM workers WHERE crew = ? ORDER BY id", [Text(crew)])
      .map(row => row.int64(0))
    for id in ids {
      change(tx, id, "director = ?", [Text(self.director)], when="1") |> ignore
    }
    ids
  })
  if taken.is_empty() {
    raise no_crew(crew)
  }
  self.list(all=false)
}

///|
fn no_crew(crew : String) -> Error {
  Refuse(
    NoWorker,
    message="no crew `\{crew}`",
    fix="give the original crew title, without an added tab number",
  )
}

///|
fn Worker::done_and_closed(self : Worker) -> Bool {
  self.state == "done" && self.block == ""
}

///|
/// `list`: the tasks of each crew with one unfinished or a pane open.
fn Crew::list(self : Crew, all~ : Bool) -> @core.Answer raise {
  let workers = self.mine(when="state != 'stopped'")
  let open = []
  let closed = []
  for worker in workers {
    if worker.done_and_closed() {
      closed.push(worker)
    } else {
      open.push(worker)
    }
  }
  let crews = open.map(w => w.crew)
  let active = (w : Worker) => crews.contains(w.crew)
  let shown = if all { workers.filter(active) } else { open }
  let answer : Map[String, Json] = {
    "workers": Json::array(shown.map(w => self.json(w))),
  }
  if !all {
    let names = closed.filter(active).map(w => w.name)
    answer["closed"] = ToJson::to_json(names.length())
    answer["closed_names"] = ToJson::to_json(names)
  }
  said(Json::object(answer))
}

///|
/// `log`: all the crew did, and each question its director answered.
fn Crew::log(self : Crew, crew : String?) -> @core.Answer raise {
  let crew = match (crew, self.mine().last()) {
    (Some(crew), _) => crew
    (None, Some(worker)) => worker.crew
    (None, None) => raise self.no_worker("any")
  }
  let (workers, answers, edits) = self.store.read(tx => {
    let workers = tx
      .query("SELECT \{columns} FROM workers WHERE crew = ? ORDER BY id", [
        Text(crew),
      ])
      .map(worker_of)
    let answers = tx
      .query(
        "SELECT worker, name, question, answer FROM answers JOIN workers ON workers.id = worker WHERE crew = ? ORDER BY answers.id",
        [Text(crew)],
      )
      .map(history)
    let edits = tx
      .query(
        "SELECT worker, name, what, edits.task AS task_before FROM edits JOIN workers ON workers.id = worker WHERE crew = ? ORDER BY edits.id",
        [Text(crew)],
      )
      .map(history)
    (workers, answers, edits)
  })
  if workers.is_empty() {
    raise no_crew(crew)
  }
  said({
    "crew": Json::string(crew),
    "workers": Json::array(workers.map(w => self.with_run(w))),
    "answers": Json::array(answers),
    "edits": Json::array(edits),
  })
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
  if worker.state is ("done" | "exited") && missing(worker.block) {
    self.set(id, "block = ''", [], when="state = ? AND block = ?", args=[
      Text(worker.state),
      Text(worker.block),
    ])
    |> ignore
    return
  }
  if worker.state == "exited" {
    // It was taken for gone, and its engine runs.
    if ended(worker.block) is Some(false) {
      self.set(
        id,
        "state = 'working', told = 0, nudged = 0, idle_since = NULL",
        [],
        when="state = 'exited' AND block = ?",
        args=[Text(worker.block)],
      )
      |> ignore
    }
    return
  }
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
  guard ended(worker.block) is Some(over) else { return }
  if over {
    self.news(id, "exited", from=live)
    return
  }
  guard call(worker.block, "program_status") is Some(status) else { return }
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
    _ if !(worker.state is ("working" | "blocked")) => return
    said => {
      let shown = screen(worker.block)
      if @crew.dialog(shown) is Some(dialog) {
        self.answer(worker, dialog)
        return
      }
      if worker.prompt is Some(prompt) &&
        said is Some(state) &&
        state != "blocked" {
        // Of several commands that see it ready, one types. The prompt is kept
        // until it is typed, so none tells the worker more before it.
        if self.set(
            id,
            "pressed_at = ?",
            [Int64(now())],
            when="prompt IS NOT NULL AND pressed_at < \{now() - REDRAW}",
          ) {
          paste(worker.block, prompt)
          self.set(id, "prompt = NULL, idle_since = NULL", []) |> ignore
          self.set(id, "state = 'working'", [], when="state = 'blocked'")
          |> ignore
        }
        return
      }
      if worker.state == "blocked" {
        return
      }
      if said is Some("blocked") {
        // An engine may say so before it draws the dialog.
        match worker.idle_since {
          Some(since) if now() - since >= GRACE => self.news(id, "blocked")
          Some(_) => ()
          None => self.idle(id)
        }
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
    self.idle(id)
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
/// Notes that the worker `id` stopped now, unless it is noted.
fn Crew::idle(self : Crew, id : Int64) -> Unit raise {
  self.set(
    id,
    "idle_since = ?",
    [Int64(now())],
    when="state = 'working' AND idle_since IS NULL",
  )
  |> ignore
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
/// Tend active panes together, and those of the exited, skipping the crew's
/// closed reports.
async fn Crew::tend_all(self : Crew) -> Unit {
  let workers = self.mine(
    when="state != 'queued' AND (\{active} OR state = 'exited' AND block != '')",
  )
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
  // One of those that see the limit at once hands over.
  guard self.set(
    id,
    "state = 'starting', started_at = ?",
    [Int64(now())],
    when="state = 'working'",
  ) else {
    return
  }
  if worker.account is Some(account) {
    book_limit(account)
  }
  self.measure(id)
  let picked = Some(self.pick(self.get(id).wish)) catch { _ => None }
  guard picked is Some(picked) &&
    (picked.account is None || picked.account != worker.account) else {
    self.news(id, "limited", from="state = 'starting'")
    return
  }
  let working = self.launch(worker, picked, self.brief(worker)) catch {
    _ => {
      self.news(id, "limited", from="state = 'starting'")
      return
    }
  }
  if working is Some(_) {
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
  // Why a worker that can start did not, and when it is tried again.
  let mut short = None
  let mut again = 0L
  for ;; {
    self.tend_all()
    if now() >= again {
      short = self.advance()
      again = if short is None { 0L } else { now() + 60000L }
    }
    let timed_out = timeout is Some(seconds) &&
      now() - started >= seconds.to_int64() * 1000L
    if self.news_of(ids, all~, timed_out~, short=short is Some(_)) is Some(news) {
      if news.events.is_empty() &&
        news.working.is_empty() &&
        short is Some(error) {
        raise error
      }
      self.measure_all(news.events.map(w => w.id))
      let timed_out = timed_out && news.events.is_empty() && news.live
      let told = (workers : Array[Worker]) => {
        Json::array(workers.map(w => self.json(w)))
      }
      let json : Map[String, Json] = {
        "events": Json::array(news.events.map(w => self.with_run(w))),
        "working": told(news.working),
        "queued": told(news.queued),
        "timed_out": Json::boolean(timed_out),
      }
      if news.events.any(w => w.state == "limited") {
        json["engines"] = Json::array(self.engines())
      }
      json["awaiting_review"] = Json::array(
        news.review.map(w => {
          "worker": Json::string(w.id.to_string()),
          "name": Json::string(w.name),
          "dir": Json::string(w.dir),
        }),
      )
      if !news.review.is_empty() {
        json["stop_command"] = Json::string(self.stopping(news.review))
      }
      return if timed_out {
        TimedOut(json=Json::object(json).stringify())
      } else {
        said(Json::object(json))
      }
    }
    @async.sleep(700)
  }
}

///|
/// What a `wait` tells from one snapshot, including open reports already
/// heard on an earlier wait.
priv struct News {
  events : Array[Worker]
  working : Array[Worker]
  queued : Array[Worker]
  review : Array[Worker]
  live : Bool
}

///|
/// The workers `ids` (none: all of this director's) with news not told yet,
/// told now, those at work and those queued, as one moment of the store; `None` when a
/// `wait` has nothing to answer yet, and nothing is told.
fn Crew::news_of(
  self : Crew,
  ids : Array[Int64],
  all~ : Bool,
  timed_out~ : Bool,
  short~ : Bool,
) -> News? raise {
  let (news, _) = self.store.write(dry_run=false, tx => {
    let read = more => self.workers(tx, more)
    let named = (w : Worker) => ids.is_empty() || ids.contains(w.id)
    let all_working = read("state IN ('working', 'starting')")
    // With no quota (`short`), one that is ready goes nowhere.
    let live = !all_working.is_empty() || (!short && !read(ready).is_empty())
    let working = all_working.filter(named)
    let queued = read("state = 'queued'").filter(named)
    let events = read(
      "told = 0 AND state NOT IN ('queued', 'working', 'starting', 'stopped')",
    ).filter(named)
    let needs = events.any(w => w.state != "done")
    let due = (working.is_empty() && (queued.is_empty() || !live)) ||
      timed_out ||
      needs ||
      (!all && !events.is_empty())
    guard due else { return None }
    for worker in events {
      tx.execute("UPDATE workers SET told = 1 WHERE id = ?", [Int64(worker.id)])
    }
    // The reminder is for all of this director's open reports, even when
    // only one worker's news was requested. Reading it consumes no event.
    let review = read("state = 'done' AND block != ''")
    Some({ events, working, queued, review, live, })
  })
  news
}

///|
/// `tell`: types `text` in the worker's pane; it is at work again.
async fn Crew::tell(self : Crew, name : String, text : String) -> @core.Answer {
  let id = self.find(name).id
  let worker = self.listening(id)
  // Kept with the task, for an engine that takes it over.
  let added = if worker.state == "asking" {
    "\n\nASKED OF THE DIRECTOR: \{worker.result.unwrap_or("")}\nITS ANSWER: \{text}"
  } else {
    "\n\nLATER, FROM THE DIRECTOR: \{text}"
  }
  // Before the text is typed, so a quick report is not overwritten.
  let set = self.set(
    id,
    "\{again}, task = task || ?",
    [Text(added)],
    when=hears,
  )
  guard set else { raise self.gone(self.get(id)) }
  if worker.state == "asking" {
    self.store.write(dry_run=false, tx => {
      tx.execute(
        "INSERT INTO answers (worker, question, answer, at) VALUES (?, ?, ?, ?)",
        [Int64(id), Text(worker.result.unwrap_or("")), Text(text), Int64(now())],
      )
    })
    |> ignore
  }
  self.say(worker, text)
  said(self.json(self.get(id)))
}

///|
/// Sets a worker that is told more to work again.
let again : String = "state = 'working', result = NULL, reported_at = NULL, told = 0, nudged = 0, idle_since = NULL"

///|
/// Holds of a worker whose pane takes text.
let hears : String = "state NOT IN ('queued', 'starting', 'stopped', 'exited') AND block != ''"

///|
/// Types `text`, the director's, at the worker.
async fn Crew::say(self : Crew, worker : Worker, text : String) -> Unit {
  paste(
    worker.block,
    "\{text}\n\n(From the director. The same rules hold; when finished, report again with `\{self.line("done", worker.id)} --result-file -`.)",
  )
}

///|
/// The refusal of a worker whose pane is gone.
fn Crew::gone(self : Crew, worker : Worker) -> Error {
  Refuse(
    NoWorker,
    message="worker \{worker.id} (\{worker.name}) is \{worker.state}: it has no pane",
    fix=self.steps(worker),
  )
}

///|
/// What a worker refused a command can take as it is: only commands its state
/// accepts, since one that refuses in turn sends the director in a circle.
/// Closing its pane opens the way to `then`, but not when it is done.
fn Crew::steps(
  self : Crew,
  worker : Worker,
  then~ : String = "this again",
) -> String {
  let { id, crew, name, dir, state, .. } = worker
  let tell = "`\{self.command("tell \{id} --text \"…\"")}` gives it more"
  match state {
    "queued" =>
      "`\{self.command("edit \{id} --task \"…\"")}` changes its task before it starts"
    "stopped" | "exited" =>
      "`\{self.command("retry \{id}")}` starts its task again"
    "done" if worker.done_and_closed() =>
      "`\{self.command("start --crew \{quoted(crew)} --name \{quoted(name)} --dir \{quoted(dir)} --task \"…\"")}` gives the task to a new one"
    "done" => tell
    _ => "\{tell}; or, `\{self.stopping([worker])}`, then \{then}"
  }
}

///|
/// The worker `id` once its pane takes text: it has one, it was typed its
/// prompt, and it shows no dialog, which would take the text for its answer.
/// Those known are answered; 30 s at most.
async fn Crew::listening(self : Crew, id : Int64) -> Worker {
  let until = now() + 30000L
  for ;; {
    let worker = self.get(id)
    if worker.state is ("queued" | "stopped" | "exited") ||
      worker.done_and_closed() {
      raise self.gone(worker)
    }
    if worker.state != "starting" {
      match @crew.dialog(screen(worker.block)) {
        None if worker.prompt is None => return worker
        None => self.tend(worker)
        Some(dialog) => self.answer(worker, dialog)
      }
    }
    if now() > until {
      raise Refuse(
        NoRex,
        message="\{@crew.say(self.json(worker))}. Its pane takes no text or shows a dialog.",
        fix="read `\{self.command("show \{id}")}`, and answer its pane with `rex send-key`",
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
  // A pane can report before Rex has returned its id to the launcher.
  // A report sent on its behalf must never attach the director's pane.
  let at : @moondb.Value = if state == "done" { Int64(now()) } else { Null }
  let pane = @moondb.Value::Text(self.director)
  let set = self.set(
    worker.id,
    "state = ?, result = ?, reported_at = ?, told = 0, " +
    "block = CASE WHEN state = 'starting' AND ? NOT IN ('', director) THEN ? ELSE block END",
    [Text(state), Text(text), at, pane, pane],
    when="state NOT IN ('queued', 'stopped')",
  )
  guard set else { raise self.gone(worker) }
  said(self.json(self.get(worker.id)))
}

///|
/// `stop`: closes the panes of the workers named, of a crew, or of all.
async fn Crew::stop(
  self : Crew,
  names : Array[String],
  crew~ : String?,
  all~ : Bool,
) -> @core.Answer {
  let workers = match (names, crew, all) {
    ([_, ..], None, false) => names.map(name => self.find(name))
    ([], Some(crew), false) => {
      let workers = self.mine().filter(w => w.crew == crew)
      if workers.is_empty() {
        raise no_crew(crew)
      }
      workers
    }
    ([], None, true) => self.mine()
    _ =>
      raise Refuse(
        Usage,
        message="name the workers to stop, or give one of `--crew` and `--all`",
        fix="`\{self.command("list")}` lists them",
      )
  }
  let stopped = []
  for worker in workers {
    // One that is done stays so, for those that come after it.
    let set = if worker.state == "done" {
      "block = ''"
    } else {
      "state = 'stopped'"
    }
    if worker.state != "stopped" && !worker.done_and_closed() {
      self.measure(worker.id)
      close_pane(worker.block)
      self.set(worker.id, set, []) |> ignore
      stopped.push(Json::string(worker.id.to_string()))
    }
  }
  said({ "stopped": Json::array(stopped) })
}
