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
/// Opens a pane that runs `argv` in `dir`, labelled `name`: beside the
/// latest of its crew's other `panes`, or in a new tab named for the crew
/// when there is none or the last tab is full (`<crew> 2`). Answers its block.
async fn open_pane(
  panes : Array[String],
  dir : String,
  crew : String,
  name : String,
  argv : Array[String],
) -> String {
  let sizes = []
  for block in panes {
    if call(block, "size") is Some(size) &&
      field(size, "columns") is Some(Number(columns, ..)) &&
      field(size, "rows") is Some(Number(rows, ..)) {
      sizes.push((block, columns.to_int(), rows.to_int()))
    }
  }
  let tab = sizes.length() / TAB + 1
  let sizes = sizes[sizes.length() - sizes.length() % TAB:].to_owned()
  let out = match @crew.place(sizes) {
    Some((block, side)) =>
      rex(
        [
          "split",
          "-b",
          block,
          "--split=\{side}",
          "-c",
          dir,
          "--label",
          name,
          "--focus=false",
          "--json",
          "--",
          ..argv,
        ],
      )
    None => {
      let session = match director() {
        "" => []
        block => ["-s", block]
      }
      rex(
        [
          "window",
          "new",
          if tab == 1 {
            crew
          } else {
            "\{crew} \{tab}"
          },
          ..session,
          "-c",
          dir,
          "--focus=false",
          "--json",
          "--",
          ..argv,
        ],
      )
    }
  }
  let json = @json.parse(out) catch { _ => Json::null() }
  guard field(json, "block_ids") is Some(Array([String(block), ..])) else {
    raise Refuse(
      NoRex,
      message="`rex` answered no pane: \{out}",
      fix="see `rex whoami`, then run the command again",
    )
  }
  if sizes.is_empty() {
    // A new tab takes no label for its first pane.
    on_pane(block, ["block", "rename", block, name]) |> ignore
  }
  block
}

///|
/// Runs `rex` on `args`, which name the worker's pane `block`; `None` when
/// the pane is gone. The one way to a worker's pane: Rex takes an empty name
/// for the caller's own pane, the director's, which no command may touch.
async fn on_pane(
  block : String,
  args : Array[String],
  input? : String,
) -> String? {
  if block == "" || block == director() {
    return None
  }
  match run("rex", args, input?) {
    Some({ code: 0, out, .. }) => Some(out)
    _ => None
  }
}

///|
/// What `block`'s method `name` answers; `None` when the pane is gone.
async fn call(block : String, name : String) -> Json? {
  match on_pane(block, ["block", "call", "-b", block, name]) {
    Some(out) => Some(@json.parse(out)) catch { _ => None }
    _ => None
  }
}

///|
/// The text on `block`'s screen; empty when the pane is gone.
async fn screen(block : String) -> String {
  match on_pane(block, ["capture", "-b", block, "--trim"]) {
    Some(out) => out
    None => ""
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
    Some(_) => ()
    None =>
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
/// The engine, model and account with quota left that stablehand picks, of
/// `engine` alone when one is named. Without stablehand, the engine named,
/// on its own login.
async fn pick(engine : @crew.Engine?, model : String?) -> Pick {
  let narrow = match engine {
    Some(engine) => ["--engine", engine.account_kind()]
    None => []
  }
  let said = run("stablehand", ["pick", ..narrow])
  if said is Some({ code: 0, out, .. }) {
    let json = @json.parse(out) catch { _ => Json::null() }
    if field(json, "engine") is Some(String(name)) &&
      @crew.Engine::parse(name) is Some(engine) {
      let string = key => {
        match field(json, key) {
          Some(String(text)) => Some(text)
          _ => None
        }
      }
      return {
        engine,
        model: match model {
          Some(_) => model
          None => string("model")
        },
        account: string("account"),
      }
    }
    raise Refuse(
      NoEngine,
      message="no engine can take one more session now: \{passed_over(json)}",
      fix="start with no `--engine`, for any with quota; `stablehand status` says when a window resets",
    )
  }
  guard engine is Some(engine) else {
    raise Refuse(
      NoEngine,
      message="stablehand, which picks the engine, is missing or refused",
      fix="name one with `--engine`, or see `stablehand pick`",
    )
  }
  { engine, model, account: None, }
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
      finding: "`stablehand` does not answer: `start` needs `--engine`, and no other engine takes over at a limit",
      fix: "brew install sunfmin/tap/stablehand",
    })
  }
  for program in ["codex", "agy", "claude"] {
    if run(program, ["--version"]) is None {
      findings.push({
        finding: "`\{program}` is not on PATH",
        fix: "install it, or never start a worker on it",
      })
    }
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
