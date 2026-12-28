///|
/// The binary's name, as its messages write it.
pub let binary : String = "ringmaster"

///|
/// What `doctor` found, and the line that fixes it.
#derive(Eq, Debug)
pub(all) struct Finding {
  finding : String
  fix : String
}

///|
/// Why `ringmaster` refused a command.
#derive(Eq, Debug)
pub(all) enum Refusal {
  /// The arguments do not parse.
  Usage
  /// The store cannot be opened, read or written.
  BadStore
  /// The store is at a version newer than this binary knows.
  StoreNewer
  /// `changes --since` names a cursor older than the changes kept.
  CursorExpired
  /// No worker of this director has the id or name.
  NoWorker
  /// Rex is missing or refused a call.
  NoRex
  /// No engine can take the work now.
  NoEngine
  /// rolesmith is missing or has no such role.
  NoRole
}

///|
/// Every refusal, in the order the manual lists them.
pub fn Refusal::all() -> Array[Refusal] {
  [
    Usage,
    BadStore,
    StoreNewer,
    CursorExpired,
    NoWorker,
    NoRex,
    NoEngine,
    NoRole,
  ]
}

///|
pub impl @help.Table for Refusal with fn code(self) {
  match self {
    Usage => "usage"
    BadStore => "bad_store"
    StoreNewer => "store_newer"
    CursorExpired => "cursor_expired"
    NoWorker => "no_worker"
    NoRex => "no_rex"
    NoEngine => "no_engine"
    NoRole => "no_role"
  }
}

///|
pub impl @help.Table for Refusal with fn help(self) {
  match self {
    Usage =>
      "The arguments do not parse: the message names what is wrong, and the command's `--help` says what it takes."
    BadStore =>
      "The store (`--db`, `RINGMASTER_DB`) cannot be opened, read or written: the message names the file and SQLite's reason."
    StoreNewer =>
      "The store is at a version newer than this binary knows: upgrade `ringmaster`; an older binary never writes it."
    CursorExpired =>
      "`changes --since` names a cursor older than the changes the store keeps: read the store whole again, then follow on from the cursor it answers."
    NoWorker =>
      "No worker of yours has the id or name. See `ringmaster list --all`."
    NoRex =>
      "Rex, whose panes the workers run in, is missing or refused a call: the message holds its words."
    NoEngine =>
      "No engine can take the work now: none has quota left, or the one named is not on PATH."
    NoRole =>
      "rolesmith, which keeps the roles `--role` names, is missing or refused one: the message holds its words."
  }
}

///|
/// One reason a command was refused: its code, what happened, its fix.
#derive(Eq, Debug)
pub(all) struct Fault {
  code : Refusal
  message : String
  fix : String
}

///|
/// What a command answers: the one JSON object it prints. Its lists are
/// `FixedArray`s: `moon prove` 0.1.20261207 cannot read an `Array` in an
/// enum's payload.
#derive(Eq, Debug)
pub(all) enum Answer {
  /// `doctor`'s answer: each finding with its fix.
  Doctor(findings~ : FixedArray[Finding])
  /// `changes`' answer: each change after `--since`, and the store's cursor
  /// to follow on from. Each change is its JSON as text: `moon prove`
  /// cannot read a `Json`.
  Changes(changes~ : FixedArray[String], cursor~ : String)
  /// `db export`'s answer: the whole store, its JSON as text.
  Exported(store~ : String)
  /// What a command of the crew answers, its JSON as text: a worker, the
  /// workers, their events, or those stopped.
  Crew(json~ : String)
  /// A `wait` that timed out: its answer, its JSON as text.
  TimedOut(json~ : String)
  /// A refusal, naming every fault at once.
  Refused(error~ : String, faults~ : FixedArray[Fault])
}

///|
/// An exit code: 0 for an answer, 1 to 125 for a refusal, so it never reads
/// as a signal or a shell's own code. Its one constructor checks the bound.
#derive(Eq, Debug)
pub struct ExitCode {
  code : Int32
}

///|
/// The only way to make an exit code: `moon prove` refuses one past 125.
pub fn ExitCode::new(
  code : Int32,
) -> ExitCode where {
  proof_require: 0 <= code && code <= 125,
} {
  { code, }
}

///|
/// The code, for the process to exit with.
pub fn ExitCode::get(self : ExitCode) -> Int32 {
  self.code
}

///|
/// The exit code a command refused for this reason exits with.
pub fn Refusal::exit_code(
  self : Refusal,
) -> ExitCode where {
  proof_ensure: result => 0 <= result.code && result.code <= 125,
} {
  match self {
    Usage => ExitCode::new(2)
    BadStore => ExitCode::new(3)
    StoreNewer => ExitCode::new(4)
    CursorExpired => ExitCode::new(5)
    NoWorker => ExitCode::new(40)
    NoRex => ExitCode::new(41)
    NoEngine => ExitCode::new(42)
    NoRole => ExitCode::new(43)
  }
}

///|
/// The answer when the arguments did not parse: `message` says why; its fix
/// points at the help of `command`, the command they name, else the index.
pub fn Answer::usage(message : String, command? : String) -> Answer {
  let help = match command {
    Some(command) => "\{binary} \{command} --help"
    None => "\{binary} --help"
  }
  Answer::refuse(
    Usage,
    message,
    "run `\{help}`, then the command with what it takes",
  )
}

///|
/// The answer refusing for `code`: `message` says what happened, `fix` what
/// to do.
pub fn Answer::refuse(code : Refusal, message : String, fix : String) -> Answer {
  Refused(error=message, faults=[{ code, message, fix, }])
}

///|
/// The exit code: derived here, from the first fault's refusal.
pub fn Answer::exit_code(
  self : Answer,
) -> ExitCode where {
  proof_ensure: result => 0 <= result.code && result.code <= 125,
} {
  match self {
    Refused(faults~, ..) =>
      if faults.length() > 0 {
        faults[0].code.exit_code()
      } else {
        ExitCode::new(1)
      }
    // A wait that timed out: not a refusal, what it saw.
    TimedOut(..) => ExitCode::new(19)
    _ => ExitCode::new(0)
  }
}
