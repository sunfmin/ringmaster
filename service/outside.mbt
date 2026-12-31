// The programs `ringmaster` runs, a function per command.

///|
/// What a program said: its exit code, stdout and stderr.
priv struct Said {
  code : Int32
  out : String
  err : String
}

///|
/// Runs `program` on `args`, `input` on its stdin; `None` when it cannot be
/// run at all.
async fn run(program : String, args : Array[String], input? : String) -> Said? {
  let mut said : Said? = None
  @async.with_task_group(group => {
    let stdin : @process.ProcessInput = match input {
      None => Empty
      Some(input) => {
        let (read, write) = @process.write_to_process()
        group.add_defer(() => read.close())
        group.spawn_bg(() => {
          defer write.close()
          write.text.write_string(input) catch {
            _ => ()
          }
        })
        Shared(read)
      }
    }
    let ran = @process.run(
      program,
      args,
      stdin~,
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=_ => true,
    )
    said = Some({
      code: ran.exit_code,
      out: ran.stdout_text(),
      err: ran.stderr_text(),
    })
  }) catch {
    error => if @async.is_being_cancelled() { raise error } else { return None }
  }
  said
}

///|
/// Runs `rex` on `args`, refusing `no_rex` with its words when it fails.
async fn rex(args : Array[String]) -> String {
  match run("rex", args) {
    Some({ code: 0, out, .. }) => out
    Some({ err, .. }) =>
      raise Refuse(
        NoRex,
        message="`rex \{args[0]}` failed: \{err.trim()}",
        fix="run this from a Rex pane, and see `rex whoami`",
      )
    None =>
      raise Refuse(
        NoRex,
        message="`rex` is not on PATH",
        fix="put `rex` on PATH: the workers run in its panes",
      )
  }
}

///|
/// The pane this runs in, whose workers are this director's; empty outside
/// Rex.
fn director() -> String {
  @env.get_env_var("REX_BLOCK").unwrap_or("")
}

///|
/// How many panes a tab holds, so each stays wide enough to read.
const TAB : Int32 = 4

///|
/// The live tabs of this Rex session, with the panes in each.
async fn tabs() -> Array[(String, Array[String])] {
  let out = rex(["window", "ls", "--json"])
  let json = @json.parse(out) catch { _ => Json::null() }
  guard field(json, "windows") is Some(Array(windows)) else {
    raise Refuse(
      NoRex,
      message="Rex did not list the tabs of this session",
      fix="check `rex window ls --json` from the director's pane",
    )
  }
  let tabs = []
  for window in windows {
    guard window is { "label": String(label), "layers": Array(layers), .. } else {
      continue
    }
    let blocks = []
    for layer in layers {
      if layer is { "blocks": Array(panes), .. } {
        for pane in panes {
          if pane is { "block_id": String(id), .. } {
            blocks.push(id)
          }
        }
      }
    }
    tabs.push((label, blocks))
  }
  tabs
}

///|
/// Split the largest crew pane in the first tab with room. A new tab
/// gets the first free name, even when an earlier tab has gone away.
async fn seat(
  panes : Array[String],
  crew : String,
) -> (String, (String, String)?) {
  let labels = []
  for (label, blocks) in tabs() {
    labels.push(label)
    if blocks.length() >= TAB {
      continue
    }
    let sizes = []
    for block in blocks {
      if panes.contains(block) &&
        call(block, "size") is Some(size) &&
        field(size, "columns") is Some(Number(columns, ..)) &&
        field(size, "rows") is Some(Number(rows, ..)) {
        sizes.push((block, columns.to_int(), rows.to_int()))
      }
    }
    if @crew.place(sizes) is Some(place) {
      return (label, Some(place))
    }
  }
  let mut label = crew
  for n = 2; labels.contains(label); n = n + 1 {
    label = "\{crew} \{n}"
  }
  (label, None)
}

///|
/// Opens a pane without moving focus. Answers its block and actual tab name.
async fn open_pane(
  panes : Array[String],
  worker : Worker,
  argv : Array[String],
) -> (String, String) {
  let { dir, crew, name, .. } = worker
  let (tab, split) = seat(panes, crew)
  let command = match split {
    Some((block, side)) =>
      ["split", "-b", block, "--split=\{side}", "--label", name]
    None => {
      let session = match director() {
        "" => []
        block => ["-s", block]
      }
      ["window", "new", tab, ..session]
    }
  }
  let out = rex([..command, "-c", dir, "--focus=false", "--json", "--", ..argv])
  let json = @json.parse(out) catch { _ => Json::null() }
  guard field(json, "block_ids") is Some(Array([String(block), ..])) else {
    raise Refuse(
      NoRex,
      message="`rex` answered no pane: \{out}",
      fix="see `rex whoami`, then run the command again",
    )
  }
  if split is None {
    // A new tab takes no label for its first pane.
    on_pane(block, ["block", "rename", block, name]) |> ignore
  }
  (block, tab)
}

///|
/// Runs `rex` on the worker's pane. Rex takes an empty name
/// for the caller's own pane, the director's, which no command may touch.
async fn on_pane(
  block : String,
  args : Array[String],
  input? : String,
) -> Said? {
  if block == "" || block == director() {
    return None
  }
  run("rex", args, input?)
}

///|
/// Only Rex's not-found response confirms closure. The server can be down,
/// or a live pane can be outside the director's current session.
async fn missing(block : String) -> Bool {
  on_pane(block, ["block", "call", "-b", block, "size"])
  is Some({ code: 3, .. })
}

///|
/// Whether `block` is closed or its program ended; `None` when Rex does not
/// say: it cannot be read, or the pane is the caller's own, as when a worker
/// looks at itself.
async fn ended(block : String) -> Bool? {
  match on_pane(block, ["block", "call", "-b", block, "process"]) {
    Some({ code: 3, .. }) => Some(true)
    Some({ code: 0, out, .. }) => {
      let process = @json.parse(out) catch { _ => return None }
      match field(process, "last_exit") {
        Some(Object(_)) => Some(true)
        Some(Null) => Some(false)
        _ => None
      }
    }
    _ => None
  }
}

///|
/// What `block`'s method `name` answers; `None` when Rex answers nothing: the
/// pane may be gone, or not be read (`ended` tells).
async fn call(block : String, name : String) -> Json? {
  match on_pane(block, ["block", "call", "-b", block, name]) {
    Some({ code: 0, out, .. }) => Some(@json.parse(out)) catch { _ => None }
    _ => None
  }
}

///|
/// The text on `block`'s screen; empty when the pane is gone.
async fn screen(block : String) -> String {
  match on_pane(block, ["capture", "-b", block, "--trim"]) {
    Some({ code: 0, out, .. }) => out
    _ => ""
  }
}

///|
/// Presses `keys` in `block`, one after the other.
async fn press(block : String, keys : Array[String]) -> Unit {
  for key in keys {
    on_pane(block, ["send-key", "-b", block, key]) |> ignore
    @async.sleep(60)
  }
}

///|
/// Types `text` in `block` as one paste, then Enter.
async fn paste(block : String, text : String) -> Unit {
  match on_pane(block, ["send", "-b", block], input=@crew.pasted(text)) {
    Some({ code: 0, .. }) => ()
    _ =>
      raise Refuse(
        NoRex,
        message="the pane `\{block}` takes no text: it is closed",
        fix="start a new worker with the task",
      )
  }
  @async.sleep(150)
  press(block, ["enter"])
}

///|
/// Closes `block`; one gone already is closed.
async fn close_pane(block : String) -> Unit {
  on_pane(block, ["block", "close", block]) |> ignore
}

///|
/// What a worker is started on.
priv struct Pick {
  engine : @crew.Engine
  model : String?
  account : String?
}

///|
/// The first of the choices with quota left, on the account stablehand
/// picks; with no choice, what comes first in stablehand's order. One
/// stablehand keeps no account for, or any without stablehand, runs on its
/// engine's own login, if installed and at no limit lately.
async fn Crew::pick(self : Crew, wish : Array[@crew.Choice]) -> Pick {
  let walks = if wish.is_empty() {
    [[]]
  } else {
    wish.map(choice => {
      let engine = ["--engine", choice.engine.account_kind()]
      match choice.model {
        Some(model) => [..engine, "--model", model]
        None => engine
      }
    })
  }
  let passed = []
  for i, walk in walks {
    guard run("stablehand", ["pick", ..walk]) is Some({ code: 0, out, .. }) else {
      return self.pick_alone(wish)
    }
    let json = @json.parse(out) catch { _ => Json::null() }
    let string = key => {
      match field(json, key) {
        Some(String(text)) => Some(text)
        _ => None
      }
    }
    if string("engine") is Some(name) &&
      @crew.Engine::parse(name) is Some(engine) {
      let model = match wish.get(i) {
        Some({ model: Some(model), .. }) => Some(model)
        _ => string("model")
      }
      return { engine, model, account: string("account"), }
    }
    let own = unkept(json)
    if own.is_empty() {
      passed.push(passed_over(json))
    } else if self.first_fit(own, passed) is Some(pick) {
      return pick
    }
  }
  raise self.no_quota(passed)
}

///|
fn Crew::no_quota(self : Crew, passed : Array[String]) -> Error {
  Refuse(
    NoEngine,
    message="no engine it may run on has quota: \{passed.join("; ")}",
    fix="`\{self.command("engines")}` says what has; name that with `--engine`",
  )
}

///|
/// Every engine, in the order tried when none is named and there is no
/// stablehand.
let every : Array[@crew.Engine] = [Codex, Agy, Claude, Kimi]

///|
/// The first of the choices that can start, with no stablehand to ask.
async fn Crew::pick_alone(self : Crew, wish : Array[@crew.Choice]) -> Pick {
  let wish = if wish.is_empty() {
    every.map(engine => @crew.Choice::{ engine, model: None, })
  } else {
    wish
  }
  let passed = []
  guard self.first_fit(wish, passed) is Some(pick) else {
    raise self.no_quota(passed)
  }
  pick
}

///|
/// The first of the choices that can start on its engine's own login; why
/// each before it cannot is added to `passed`.
async fn Crew::first_fit(
  self : Crew,
  choices : Array[@crew.Choice],
  passed : Array[String],
) -> Pick? {
  for choice in choices {
    match self.unfit(choice) {
      None =>
        return Some({
          engine: choice.engine,
          model: choice.model,
          account: None,
        })
      Some(why) => passed.push("\{choice.text()}: \{why}")
    }
  }
  None
}

///|
/// How long an engine that met its limit is passed over when nothing says
/// when the limit ends, in ms.
const LIMITED : Int64 = 3600000

///|
/// Why the choice cannot start on its engine's own login, as far as this
/// store knows; `None` when it can.
async fn Crew::unfit(self : Crew, choice : @crew.Choice) -> String? {
  if run(choice.engine.name(), ["--version"]) is None {
    return Some("not on PATH")
  }
  let met = self.store.read(tx => {
    tx.query(
      "SELECT ended_at FROM runs WHERE engine = ? AND account IS NULL AND outcome = 'limited' AND ended_at > ? AND (? IS NULL OR asked IS NULL OR asked = ?) ORDER BY id DESC LIMIT 1",
      [
        Text(choice.engine.name()),
        Int64(now() - LIMITED),
        nullable(choice.model),
        nullable(choice.model),
      ],
    )
  })
  guard met is [row, ..] else { return None }
  Some("it met its limit \{(now() - row.int64(0)) / 60000L} min ago")
}

///|
/// What a worker can run on now: a row for each engine, or for each group
/// of its models that has a quota of its own.
async fn Crew::engines(self : Crew) -> Array[Json] {
  let accounts = if run("stablehand", ["status"]) is Some({ code: 0, out, .. }) &&
    field(@json.parse(out), "accounts") is Some(Array(accounts)) {
    accounts.filter(account => {
      field(account, "off") != Some(Json::boolean(true))
    })
  } else {
    return self.engines_alone()
  }
  let rows : Array[Json] = []
  for engine in every {
    let working = self.on(engine)
    // Each group's windows, and the models it is for.
    let groups : Map[String, (Array[Json], Array[Json])] = Map([])
    for account in accounts {
      guard field(account, "engine") ==
        Some(Json::string(engine.account_kind())) else {
        continue
      }
      let name = field(account, "name").unwrap_or(Json::null())
      guard field(account, "windows") is Some(Array(windows)) else { continue }
      for window in windows {
        let part = key => field(window, key).unwrap_or(Json::null())
        let group = if part("group") is String(group) { group } else { "" }
        let models = if part("models") is Array(models) { models } else { [] }
        let (shown, _) = groups.get_or_init(group, () => ([], models))
        shown.push({
          "account": name,
          "window": part("name"),
          "used_percent": part("used_percent"),
          "resets_in": part("resets_in"),
        })
      }
    }
    if groups.is_empty() {
      groups[""] = ([], [])
    }
    for group, row in groups {
      let (windows, models) = row
      let model = if models is [String(model), ..] { Some(model) } else { None }
      let (account, why) = try {
        let picked = self.pick([{ engine, model, }])
        (picked.account, None)
      } catch {
        Refuse(_, message~, ..) => (None, Some(message))
        error => raise error
      }
      rows.push({
        "engine": Json::string(engine.name()),
        "group": Json::string(group),
        "models": Json::array(models),
        "can_start": Json::boolean(why is None),
        "account": match account {
          Some(account) => Json::string(account)
          None => Json::null()
        },
        "why": match why {
          Some(why) => Json::string(why)
          None => Json::null()
        },
        "windows": Json::array(windows),
        "working": Json::number(working.to_double()),
      })
    }
  }
  rows
}

///|
/// The rows of `engines` with no stablehand: what is installed and met no
/// limit lately, its quota not known.
async fn Crew::engines_alone(self : Crew) -> Array[Json] {
  let rows : Array[Json] = []
  for engine in every {
    let why = self.unfit({ engine, model: None, })
    rows.push({
      "engine": Json::string(engine.name()),
      "group": "",
      "models": [],
      "can_start": Json::boolean(why is None),
      "account": Json::null(),
      "why": match why {
        Some(why) => Json::string(why)
        None => Json::null()
      },
      "windows": [],
      "working": Json::number(self.on(engine).to_double()),
    })
  }
  rows
}

///|
/// How many workers, whoever directs them, are at work on `engine`.
fn Crew::on(self : Crew, engine : @crew.Engine) -> Int64 raise {
  self.store.read(tx => {
    tx.query(
      "SELECT COUNT(*) FROM workers WHERE engine = ? AND state IN ('starting', 'working')",
      [Text(engine.name())],
    )[0].int64(0)
  })
}

///|
/// What `stablehand pick` walked, when it keeps no account for any of it;
/// empty when it passed over even one account it keeps, or walked no engine
/// known here.
fn unkept(json : Json) -> Array[@crew.Choice] {
  guard field(json, "why") is Some(Array(why)) &&
    why.all(one => field(one, "reason") == Some(Json::string("no_account"))) else {
    return []
  }
  why.filter_map(one => {
    guard field(one, "engine") is Some(String(name)) &&
      @crew.Engine::parse(name) is Some(engine) else {
      return None
    }
    let model = match field(one, "model") {
      Some(String(model)) => Some(model)
      _ => None
    }
    Some(@crew.Choice::{ engine, model, })
  })
}

///|
/// Why `stablehand pick` passed each account over, one sentence.
fn passed_over(json : Json) -> String {
  guard field(json, "why") is Some(Array(why)) else { return "it says not why" }
  why
  .map(one => {
    let text = key => {
      match field(one, key) {
        Some(String(text)) => text
        _ => ""
      }
    }
    "\{text("engine")} \{text("account")}: \{text("why")}"
  })
  .join("; ")
}

///|
/// Books with stablehand that `account` met its limit.
async fn book_limit(account : String) -> Unit {
  run("stablehand", ["limit", account]) |> ignore
}

///|
/// What this machine lacks to run a crew.
async fn doctor() -> Array[@core.Finding] {
  let findings : Array[@core.Finding] = []
  if !(run("rex", ["whoami", "--json"]) is Some({ code: 0, .. })) {
    findings.push({
      finding: "`rex whoami` fails: no worker can start",
      fix: "install Rex, put `rex` on PATH and start its server",
    })
  }
  if director() == "" {
    findings.push({
      finding: "REX_BLOCK is not set: this is not a Rex pane",
      fix: "run the director in a Rex pane, so its workers open beside it",
    })
  }
  if !(run("stablehand", ["order", "show"]) is Some({ code: 0, .. })) {
    findings.push({
      finding: "`stablehand` does not answer: workers run on each engine's own login, and how much quota is left is not known",
      fix: "nothing, if one account an engine is enough; else brew install sunfmin/tap/stablehand",
    })
  }
  for engine in every {
    let program = engine.name()
    if run(program, ["--version"]) is None {
      findings.push({
        finding: "`\{program}` is not on PATH",
        fix: "install it, or never start a worker on it",
      })
    }
  }
  if run("rolesmith", ["--version"]) is None {
    findings.push({
      finding: "`rolesmith` is not on PATH: no worker can be given a `--role`",
      fix: "nothing, if none needs one; else brew install sunfmin/tap/rolesmith",
    })
  }
  findings
}

///|
/// The field `name` of the object `json`.
fn field(json : Json, name : String) -> Json? {
  match json {
    Object(fields) => fields.get(name)
    _ => None
  }
}
