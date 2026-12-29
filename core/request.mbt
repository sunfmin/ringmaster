// Generated from the manual by `RINGMASTER_REQUEST=write moon test --target native -p ringmaster/cmd/main`: never edit it by hand.

///|
/// A command, as data: what the binary parsed, one variant per command of
/// the manual, each field declared by an argument of the command.
#derive(Eq, Debug)
pub(all) enum Request {
  /// `start`, as `--help` says.
  Start(crew~ : String, name~ : String, task~ : String?, task_file~ : String?, engine~ : Array[String], file~ : Array[String], dir~ : String?, kind~ : String?, role~ : Array[String], after~ : Array[String])
  /// `plan`, as `--help` says.
  Plan(crew~ : String, plan_file~ : String, dir~ : String?)
  /// `wait`, as `--help` says.
  Wait(worker~ : Array[String], all~ : Bool, timeout~ : Int32?)
  /// `tell`, as `--help` says.
  Tell(worker~ : String, text~ : String?, text_file~ : String?)
  /// `list`, as `--help` says.
  List(all~ : Bool)
  /// `show`, as `--help` says.
  Show(worker~ : String)
  /// `stop`, as `--help` says.
  Stop(worker~ : Array[String], crew~ : String?, all~ : Bool)
  /// `edit`, as `--help` says.
  Edit(worker~ : String, task~ : String?, task_file~ : String?, file~ : Array[String], after~ : Array[String], no_after~ : Bool, engine~ : Array[String], kind~ : String?, role~ : Array[String])
  /// `retry`, as `--help` says.
  Retry(worker~ : String, engine~ : Array[String])
  /// `take`, as `--help` says.
  Take(crew~ : String)
  /// `log`, as `--help` says.
  Log(crew~ : String?)
  /// `stats`, as `--help` says.
  Stats(crew~ : String?, kind~ : String?)
  /// `done`, as `--help` says.
  Done(worker~ : String, result~ : String?, result_file~ : String?)
  /// `ask`, as `--help` says.
  Ask(worker~ : String, question~ : String?, question_file~ : String?)
  /// `engines`, as `--help` says.
  Engines
  /// `doctor`, as `--help` says.
  Doctor
  /// `changes`, as `--help` says.
  Changes(since~ : String?)
  /// `db`, as `--help` says.
  Db(DbVerb)
}

///|
/// The verbs of `db`.
#derive(Eq, Debug)
pub(all) enum DbVerb {
  /// `db export`: The whole store as JSON.
  Export
}

///|
/// The request as JSON: its command under `command`, its verb under `verb`,
/// its fields beside them, an optional field `null` when `None`.
pub impl ToJson for Request with fn to_json(self) {
  match self {
    Start(crew~, name~, task~, task_file~, engine~, file~, dir~, kind~, role~, after~) =>
      @help.tagged("start", [("crew", ToJson::to_json(crew)), ("name", ToJson::to_json(name)), ("task", @help.nullable(task)), ("task_file", @help.nullable(task_file)), ("engine", ToJson::to_json(engine)), ("file", ToJson::to_json(file)), ("dir", @help.nullable(dir)), ("kind", @help.nullable(kind)), ("role", ToJson::to_json(role)), ("after", ToJson::to_json(after))])
    Plan(crew~, plan_file~, dir~) =>
      @help.tagged("plan", [("crew", ToJson::to_json(crew)), ("plan_file", ToJson::to_json(plan_file)), ("dir", @help.nullable(dir))])
    Wait(worker~, all~, timeout~) =>
      @help.tagged("wait", [("worker", ToJson::to_json(worker)), ("all", ToJson::to_json(all)), ("timeout", @help.nullable(timeout))])
    Tell(worker~, text~, text_file~) =>
      @help.tagged("tell", [("worker", ToJson::to_json(worker)), ("text", @help.nullable(text)), ("text_file", @help.nullable(text_file))])
    List(all~) => @help.tagged("list", [("all", ToJson::to_json(all))])
    Show(worker~) => @help.tagged("show", [("worker", ToJson::to_json(worker))])
    Stop(worker~, crew~, all~) =>
      @help.tagged("stop", [("worker", ToJson::to_json(worker)), ("crew", @help.nullable(crew)), ("all", ToJson::to_json(all))])
    Edit(worker~, task~, task_file~, file~, after~, no_after~, engine~, kind~, role~) =>
      @help.tagged("edit", [("worker", ToJson::to_json(worker)), ("task", @help.nullable(task)), ("task_file", @help.nullable(task_file)), ("file", ToJson::to_json(file)), ("after", ToJson::to_json(after)), ("no_after", ToJson::to_json(no_after)), ("engine", ToJson::to_json(engine)), ("kind", @help.nullable(kind)), ("role", ToJson::to_json(role))])
    Retry(worker~, engine~) =>
      @help.tagged("retry", [("worker", ToJson::to_json(worker)), ("engine", ToJson::to_json(engine))])
    Take(crew~) => @help.tagged("take", [("crew", ToJson::to_json(crew))])
    Log(crew~) => @help.tagged("log", [("crew", @help.nullable(crew))])
    Stats(crew~, kind~) =>
      @help.tagged("stats", [("crew", @help.nullable(crew)), ("kind", @help.nullable(kind))])
    Done(worker~, result~, result_file~) =>
      @help.tagged("done", [("worker", ToJson::to_json(worker)), ("result", @help.nullable(result)), ("result_file", @help.nullable(result_file))])
    Ask(worker~, question~, question_file~) =>
      @help.tagged("ask", [("worker", ToJson::to_json(worker)), ("question", @help.nullable(question)), ("question_file", @help.nullable(question_file))])
    Engines => @help.tagged("engines", [])
    Doctor => @help.tagged("doctor", [])
    Changes(since~) =>
      @help.tagged("changes", [("since", @help.nullable(since))])
    Db(Export) => @help.tagged("db", [], verb="export")
  }
}

///|
/// The request `json` holds, every key known: what [ToJson] writes, an
/// optional field or a flag also left out.
pub impl @json.FromJson for Request with fn from_json(json, path) {
  let fields = @help.Fields::new(json, path)
  let request : Request = match (fields.command(), fields.verb()) {
    ("start", None) =>
      Start(crew=fields.need("crew"), name=fields.need("name"), task=fields.optional("task"), task_file=fields.optional("task_file"), engine=fields.need("engine"), file=fields.need("file"), dir=fields.optional("dir"), kind=fields.optional("kind"), role=fields.need("role"), after=fields.need("after"))
    ("plan", None) =>
      Plan(crew=fields.need("crew"), plan_file=fields.need("plan_file"), dir=fields.optional("dir"))
    ("wait", None) =>
      Wait(worker=fields.need("worker"), all=fields.or("all", false), timeout=fields.optional("timeout"))
    ("tell", None) =>
      Tell(worker=fields.need("worker"), text=fields.optional("text"), text_file=fields.optional("text_file"))
    ("list", None) => List(all=fields.or("all", false))
    ("show", None) => Show(worker=fields.need("worker"))
    ("stop", None) =>
      Stop(worker=fields.need("worker"), crew=fields.optional("crew"), all=fields.or("all", false))
    ("edit", None) =>
      Edit(worker=fields.need("worker"), task=fields.optional("task"), task_file=fields.optional("task_file"), file=fields.need("file"), after=fields.need("after"), no_after=fields.or("no_after", false), engine=fields.need("engine"), kind=fields.optional("kind"), role=fields.need("role"))
    ("retry", None) =>
      Retry(worker=fields.need("worker"), engine=fields.need("engine"))
    ("take", None) => Take(crew=fields.need("crew"))
    ("log", None) => Log(crew=fields.optional("crew"))
    ("stats", None) =>
      Stats(crew=fields.optional("crew"), kind=fields.optional("kind"))
    ("done", None) =>
      Done(worker=fields.need("worker"), result=fields.optional("result"), result_file=fields.optional("result_file"))
    ("ask", None) =>
      Ask(worker=fields.need("worker"), question=fields.optional("question"), question_file=fields.optional("question_file"))
    ("engines", None) => Engines
    ("doctor", None) => Doctor
    ("changes", None) => Changes(since=fields.optional("since"))
    ("db", Some("export")) => Db(Export)
    (command, verb) => raise fields.unknown(command, verb)
  }
  fields.end()
  request
}
