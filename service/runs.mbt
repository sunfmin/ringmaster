///|
/// Keeps the time of the worker's latest run as its state goes from `from` to
/// `to`: it counts while the worker is at work alone.
fn clock(tx : @db.Tx, id : Int64, from : String, to : String) -> Unit raise {
  guard from != to else { return }
  let latest = "WHERE id = (SELECT MAX(id) FROM runs WHERE worker = ?)"
  if from == "working" {
    // Out of work into `starting` is a hand-over, at a limit.
    let outcome = if to == "starting" { "limited" } else { to }
    tx.execute(
      "UPDATE runs SET working_ms = working_ms + ? - resumed_at, ended_at = ?, outcome = ? \{latest}",
      [Int64(now()), Int64(now()), Text(outcome), Int64(id)],
    )
  } else if to == "working" {
    tx.execute(
      "UPDATE runs SET resumed_at = ?, ended_at = NULL, outcome = 'working', rounds = rounds + 1 \{latest}",
      [Int64(now()), Int64(id)],
    )
  } else if to is ("exited" | "stopped" | "done") {
    // One that ended before keeps how it ended.
    tx.execute(
      "UPDATE runs SET outcome = ?, ended_at = COALESCE(ended_at, ?) \{latest} AND outcome IN ('starting', 'asking', 'blocked', 'silent')",
      [Text(to), Int64(now()), Int64(id)],
    )
  }
}

///|
/// A new run of the worker on `picked`; answers its id and the key its prompt
/// opens with.
fn Crew::open_run(
  self : Crew,
  worker : Worker,
  picked : Pick,
) -> (Int64, String) raise {
  let at = now()
  let (id, _) = self.store.write(dry_run=false, tx => {
    tx.execute(
      "INSERT INTO runs (worker, engine, account, asked, started_at, resumed_at, outcome) VALUES (?, ?, ?, ?, ?, ?, 'starting')",
      [
        Int64(worker.id),
        Text(picked.engine.name()),
        nullable(picked.account),
        nullable(picked.model),
        Int64(at),
        Int64(at),
      ],
    )
    tx.query("SELECT last_insert_rowid()", [])[0].int64(0)
  })
  (id, run_key(id, at))
}

///|
/// What names a run among those of every store.
fn run_key(id : Int64, started_at : Int64) -> String {
  "\{id}-\{started_at}"
}

///|
/// Reads what the latest run of the worker `id` used from its engine's record
/// of the session, and keeps it. A record not found, or not read, changes
/// nothing: a measure never fails a command.
async fn Crew::measure(self : Crew, id : Int64) -> Unit {
  self.measured(id) catch {
    error => if @async.is_being_cancelled() { raise error }
  }
}

///|
async fn Crew::measured(self : Crew, id : Int64) -> Unit {
  let rows = self.store.read(tx => {
    tx.query(
      "SELECT id, engine, account, started_at, session FROM runs WHERE worker = ? ORDER BY id DESC LIMIT 1",
      [Int64(id)],
    )
  })
  guard rows is [row, ..] && @crew.Engine::parse(row.text(1)) is Some(engine) else {
    return
  }
  let run = row.int64(0)
  let started_at = row.int64(3)
  let session = if row.is_null(4) {
    let account = if row.is_null(2) { None } else { Some(row.text(2)) }
    session_of(engine, account, run_key(run, started_at), started_at)
  } else {
    Some(row.text(4))
  }
  guard session is Some(session) else { return }
  let record = StringBuilder()
  record.write_string(@fs.read_text(session))
  // Claude Code keeps what its subagents used in files of their own.
  if engine is Claude &&
    session.strip_suffix(".jsonl") is Some(dir) &&
    @fs.exists(dir) {
    for path in found([dir.to_owned(), "-name", "*.jsonl"]) {
      record.write_string("\n")
      record.write_string(@fs.read_text(path))
    }
  }
  guard engine.usage(record.to_string()) is Some(used) else { return }
  self.store.write(dry_run=false, tx => {
    tx.execute(
      "UPDATE runs SET session = ?, model = ?, effort = ?, calls = ?, input = ?, cached = ?, written = ?, output = ? WHERE id = ?",
      [
        Text(session),
        nullable(used.model),
        nullable(used.effort),
        Int64(used.calls),
        Int64(used.input),
        Int64(used.cached),
        Int64(used.written),
        Int64(used.output),
        Int64(run),
      ],
    )
  })
  |> ignore
}

///|
/// The engine's record of the session whose prompt opens with the run `key`,
/// begun at `started_at`.
async fn session_of(
  engine : @crew.Engine,
  account : String?,
  key : String,
  started_at : Int64,
) -> String? {
  let user = @env.get_env_var("HOME").unwrap_or("")
  // An account bound to a home of its own keeps its sessions there.
  let home = match account {
    Some(account) =>
      if run("stablehand", ["account", "show", account])
        is Some({ code: 0, out, .. }) &&
        field(@json.parse(out), "account") is Some(shown) &&
        field(shown, "home") is Some(String(home)) {
        Some(home)
      } else {
        None
      }
    None => None
  }
  let (root, name) = match engine {
    Codex => (home.unwrap_or("\{user}/.codex") + "/sessions", "*.jsonl")
    Claude => (home.unwrap_or("\{user}/.claude") + "/projects", "*.jsonl")
    Agy =>
      (
        home.unwrap_or(user) + "/.gemini/antigravity-cli/brain",
        "transcript.jsonl",
      )
  }
  let minutes = (now() - started_at) / 60000L + 2L
  let holds = []
  for opening in @crew.openings(key) {
    holds.push("-e")
    holds.push(opening)
  }
  let paths = found(
    [
      root,
      "-type",
      "f",
      "-name",
      name,
      "-mmin",
      "-\{minutes}",
      "-exec",
      "grep",
      "-lF",
      ..holds,
      "{}",
      "+",
    ],
  )
  paths.get(0)
}

///|
/// The paths `find` prints on `args`, links followed.
async fn found(args : Array[String]) -> Array[String] {
  guard run("find", ["-L", ..args]) is Some({ out, .. }) else { return [] }
  out
  .split("\n")
  .filter(path => path != "")
  .map(path => path.to_owned())
  .collect()
}

///|
/// The runs where `holds`, oldest first, as `stats` answers them.
fn Crew::runs(
  self : Crew,
  holds : String,
  params : Array[@moondb.Value],
) -> Array[Json] raise {
  self.store.read(tx => {
    tx
    .query(
      "SELECT runs.id, worker, name, kind, runs.engine, COALESCE(runs.model, asked), effort, runs.account, outcome, rounds, " +
      "(working_ms + CASE WHEN outcome = 'working' THEN \{now()} - resumed_at ELSE 0 END + 500) / 1000, " +
      "calls, input, cached, written, output, runs.started_at, ended_at, created_at, crew, block, reported_at " +
      "FROM runs JOIN workers ON workers.id = worker WHERE \{holds} ORDER BY runs.id",
      params,
    )
    .map(row => {
      let text = i => {
        if row.is_null(i) {
          Json::null()
        } else {
          Json::string(row.text(i))
        }
      }
      let number = i => {
        if row.is_null(i) {
          Json::null()
        } else {
          Json::number(row.int64(i).to_double())
        }
      }
      let json : Map[String, Json] = {
        "run": number(0),
        "worker": Json::string(row.int64(1).to_string()),
        "name": text(2),
        "kind": text(3),
        "engine": text(4),
        "model": text(5),
        "effort": text(6),
        "account": text(7),
        "outcome": text(8),
        "rounds": number(9),
        "seconds": number(10),
        "calls": number(11),
        "input": number(12),
        "cached": number(13),
        "written": number(14),
        "output": number(15),
        "started_at": number(16),
        "ended_at": number(17),
        "queued_at": number(18),
        "crew": text(19),
      }
      if row.text(8) == "done" && row.text(20) != "" {
        json["block"] = text(20)
        if !row.is_null(21) {
          json["report_age_seconds"] = report_age(row.int64(21))
        }
      }
      Json::object(json)
    })
  })
}

///|
/// The worker with its latest run, as news and `log` answer it.
fn Crew::with_run(self : Crew, worker : Worker) -> Json raise {
  let json = self.json(worker)
  if json is Object(fields) &&
    self
    .runs("runs.id = (SELECT MAX(id) FROM runs WHERE worker = ?)", [
      Int64(worker.id),
    ])
    .get(0)
    is Some(run) {
    fields["run"] = run
  }
  json
}

///|
/// `stats`: what the runs took, those of open panes measured again.
async fn Crew::stats(
  self : Crew,
  crew : String?,
  kind : String?,
) -> @core.Answer {
  let holds = ["outcome != 'starting'"]
  let params : Array[@moondb.Value] = []
  if crew is Some(crew) {
    holds.push("crew = ?")
    params.push(Text(crew))
  }
  if kind is Some(kind) {
    holds.push("kind = ?")
    params.push(Text(kind))
  }
  let holds = holds.join(" AND ")
  let open = self.store.read(tx => {
    tx
    .query(
      "SELECT DISTINCT workers.id FROM runs JOIN workers ON workers.id = worker WHERE \{holds} AND (block != '' AND state != 'stopped' OR output IS NULL)",
      params,
    )
    .map(row => row.int64(0))
  })
  self.measure_all(open)
  let runs = self.runs(holds, params)
  let json : Map[String, Json] = {
    "compared": Json::array(@crew.compare(runs)),
  }
  if crew is Some(crew) {
    if runs.is_empty() {
      raise no_crew(crew)
    }
    json["runs"] = Json::array(runs)
    let span = self.store.read(tx => {
      tx.query(
        "SELECT (COALESCE(MAX(ended_at), \{now()}) - MIN(created_at) + 500) / 1000 FROM runs JOIN workers ON workers.id = worker WHERE \{holds}",
        params,
      )[0].int64(0)
    })
    json["crew_seconds"] = Json::number(span.to_double())
  }
  said(Json::object(json))
}

///|
/// Measures the latest run of each of `ids` at once.
async fn Crew::measure_all(self : Crew, ids : Array[Int64]) -> Unit {
  @async.with_task_group(group => {
    for id in ids {
      group.spawn_bg(() => self.measure(id))
    }
  })
}
