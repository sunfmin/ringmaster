///|
/// The refusal of each of `roles` that rolesmith cannot show; `None` when it
/// shows them all.
async fn unknown_roles(roles : Array[String]) -> @core.Answer? {
  let faults : Array[@core.Fault] = []
  for role in roles {
    if rolesmith(["show", role]) is Err(message) &&
      !faults.any(fault => fault.message == message) {
      faults.push({
        code: NoRole,
        message,
        fix: "`rolesmith list` lists the roles there are",
      })
    }
  }
  guard faults is [first, ..] else { return None }
  Some(Refused(error=first.message, faults=FixedArray::from_array(faults)))
}

///|
/// What `rolesmith` prints on `args`, or why it did not.
async fn rolesmith(args : Array[String]) -> Result[String, String] {
  match run("rolesmith", args) {
    Some({ code: 0, out, .. }) => Ok(out)
    Some({ err, .. }) => Err(err.trim().to_owned())
    None =>
      Err(
        "`rolesmith` is not on PATH: `brew install sunfmin/tap/rolesmith` gives it",
      )
  }
}

///|
/// Installs the worker's roles in a directory of its own, since the one it
/// edits is every worker's, and answers what its brief says of them. A
/// directory made before keeps the revs it has, so whoever takes the task
/// over works under the same text.
async fn Crew::under(self : Crew, worker : Worker) -> String {
  guard !worker.roles.is_empty() else { return "" }
  let combination = worker.roles.join("+").replace_all(old="/", new=".")
  let dir = "\{@fs.realpath(self.db)}.roles/\{worker.id}/\{combination}"
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let args = ["--into", "agents", "--no-install", "--project", dir, "--json"]
  let out = match rolesmith(["use", ..worker.roles, ..args]) {
    Ok(out) => out
    Err(message) =>
      raise Refuse(
        NoRole,
        message~,
        fix="mend that, or `\{self.command("edit \{worker.id}")} --role` another, then `\{self.command("retry \{worker.id}")}`",
      )
  }
  let json = @json.parse(out)
  let cores = []
  for key in ["roles", "required"] {
    guard field(json, key) is Some(Array(roles)) else { continue }
    for role in roles {
      guard role is { "name": String(name), .. } else { continue }
      cores.push("- \{dir}/.agents/skills/rolesmith-\{name}/SKILL.md")
    }
  }
  (
    $|
    $|
    $|YOUR ROLES: \{worker.roles.join(", ")}. Before anything else read each of these files whole. They hold for all you do here; where one differs from the RULES below, the RULES win.
    $|\{cores.join("\n")}
    $|- A skill one of them names, `<skill>` of `<role>`, is the file rolesmith-<role>-<skill>/SKILL.md in the same skills directory: read it when your task meets its description.
    $|- Then run `rolesmith doctor --project \{quoted(dir)}`, and the fix it gives for each program missing. A credential missing: never make one up, go on with what does not need it, and say so in your report.
  )
}
