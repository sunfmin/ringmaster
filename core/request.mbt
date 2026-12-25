// Generated from the manual by `RINGMASTER_REQUEST=write moon test --target native -p ringmaster/cmd/main`: never edit it by hand.

///|
/// A command, as data: what the binary parsed, one variant per command of
/// the manual, each field declared by an argument of the command.
#derive(Eq, Debug)
pub(all) enum Request {
  /// `start`, as `--help` says.
  Start(crew~ : String, name~ : String, task~ : String?, task_file~ : String?, engine~ : String?, model~ : String?, file~ : Array[String], dir~ : String?)
  /// `wait`, as `--help` says.
  Wait(worker~ : Array[String], all~ : Bool, timeout~ : Int32?)
  /// `tell`, as `--help` says.
  Tell(worker~ : String, text~ : String?, text_file~ : String?)
  /// `list`, as `--help` says.
  List
  /// `show`, as `--help` says.
  Show(worker~ : String)
  /// `stop`, as `--help` says.
  Stop(worker~ : Array[String], all~ : Bool)
  /// `done`, as `--help` says.
  Done(worker~ : String, result~ : String?, result_file~ : String?)
  /// `ask`, as `--help` says.
  Ask(worker~ : String, question~ : String?, question_file~ : String?)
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
    Start(crew~, name~, task~, task_file~, engine~, model~, file~, dir~) =>
      @help.tagged("start", [("crew", ToJson::to_json(crew)), ("name", ToJson::to_json(name)), ("task", @help.nullable(task)), ("task_file", @help.nullable(task_file)), ("engine", @help.nullable(engine)), ("model", @help.nullable(model)), ("file", ToJson::to_json(file)), ("dir", @help.nullable(dir))])
    Wait(worker~, all~, timeout~) =>
      @help.tagged("wait", [("worker", ToJson::to_json(worker)), ("all", ToJson::to_json(all)), ("timeout", @help.nullable(timeout))])
    Tell(worker~, text~, text_file~) =>
      @help.tagged("tell", [("worker", ToJson::to_json(worker)), ("text", @help.nullable(text)), ("text_file", @help.nullable(text_file))])
    List => @help.tagged("list", [])
    Show(worker~) => @help.tagged("show", [("worker", ToJson::to_json(worker))])
    Stop(worker~, all~) =>
      @help.tagged("stop", [("worker", ToJson::to_json(worker)), ("all", ToJson::to_json(all))])
    Done(worker~, result~, result_file~) =>
      @help.tagged("done", [("worker", ToJson::to_json(worker)), ("result", @help.nullable(result)), ("result_file", @help.nullable(result_file))])
    Ask(worker~, question~, question_file~) =>
      @help.tagged("ask", [("worker", ToJson::to_json(worker)), ("question", @help.nullable(question)), ("question_file", @help.nullable(question_file))])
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
      Start(crew=fields.need("crew"), name=fields.need("name"), task=fields.optional("task"), task_file=fields.optional("task_file"), engine=fields.optional("engine"), model=fields.optional("model"), file=fields.need("file"), dir=fields.optional("dir"))
    ("wait", None) =>
      Wait(worker=fields.need("worker"), all=fields.or("all", false), timeout=fields.optional("timeout"))
    ("tell", None) =>
      Tell(worker=fields.need("worker"), text=fields.optional("text"), text_file=fields.optional("text_file"))
    ("list", None) => List
    ("show", None) => Show(worker=fields.need("worker"))
    ("stop", None) =>
      Stop(worker=fields.need("worker"), all=fields.or("all", false))
    ("done", None) =>
      Done(worker=fields.need("worker"), result=fields.optional("result"), result_file=fields.optional("result_file"))
    ("ask", None) =>
      Ask(worker=fields.need("worker"), question=fields.optional("question"), question_file=fields.optional("question_file"))
    ("doctor", None) => Doctor
    ("changes", None) => Changes(since=fields.optional("since"))
    ("db", Some("export")) => Db(Export)
    (command, verb) => raise fields.unknown(command, verb)
  }
  fields.end()
  request
}
