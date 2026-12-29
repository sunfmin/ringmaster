// Where a director's workers may be: in each repository one directory, and
// each crew in one.

///|
/// Holds of a worker that keeps its director in its directory: its task is
/// unfinished, or it is done with a pane that can be told more.
let active : String = "state NOT IN ('stopped', 'exited') AND (state != 'done' OR block != '')"

///|
/// The first commits of the repository `dir` is in: what its worktrees,
/// clones and copies share, whatever their remotes and later commits, and
/// two repositories begun apart do not. None when they cannot be told:
/// outside git, before the first commit, or in a shallow clone, whose
/// history git ends early.
async fn first_commits(dir : String) -> Array[String] {
  let git = async fn(args : Array[String]) -> String {
    match run("git", ["-C", dir, ..args]) {
      Some({ code: 0, out, .. }) => out.trim().to_owned()
      _ => ""
    }
  }
  guard git(["rev-parse", "--is-shallow-repository"]) == "false" else {
    return []
  }
  git(["rev-list", "--max-parents=0", "--all"])
  .split("\n")
  .filter(commit => commit != "")
  .map(commit => commit.to_owned())
  .collect()
}

///|
/// Why a place cannot be taken as things stand.
priv enum Barred {
  /// The first commits of these directories decide, and are not read yet.
  Unread(Array[String])
  Never(Error)
}

///|
/// Writes `put` if this director's workers may all be where it leaves them,
/// else writes nothing and raises why not. Those it makes active are checked
/// against the rest in its own transaction, so of two commands at once that
/// would split a repository or a crew, one is refused. Git is run between
/// transactions, and only for a second directory: what a try finds unread is
/// read, and `put` is tried again, so it does nothing outside the store.
async fn[T] Crew::enter(self : Crew, put : (@db.Tx) -> T raise) -> T {
  let commits : Map[String, Array[String]] = Map([])
  for ;; {
    let mut barred : Barred? = None
    try {
      let (answer, _) = self.store.write(dry_run=false, tx => {
        let held = self.workers(tx, active)
        let answer = put(tx)
        for worker in self.workers(tx, active) {
          if !held.any(other => other.id == worker.id) {
            barred = worker.barred(held, commits)
            if barred is Some(_) {
              fail("barred: rolled back")
            }
            held.push(worker)
          }
        }
        answer
      })
      return answer
    } catch {
      error =>
        match barred {
          Some(Unread(dirs)) =>
            for dir in dirs {
              if !commits.contains(dir) {
                commits[dir] = first_commits(dir)
              }
            }
          Some(Never(why)) => raise why
          None => raise error
        }
    }
  }
}

///|
/// Why this worker may not be active beside those of `held`, if so, by the
/// first `commits` of each directory.
fn Worker::barred(
  self : Worker,
  held : Array[Worker],
  commits : Map[String, Array[String]],
) -> Barred? {
  let dir = self.dir
  let never = (message, fix) => Some(Never(Refuse(Usage, message~, fix~)))
  if !held.any(other => other.dir == dir) {
    let unread = held
      .map(other => [dir, other.dir])
      .flatten()
      .filter(dir => !commits.contains(dir))
    if !unread.is_empty() {
      return Some(Unread(unread))
    }
    let of = dir => commits.get(dir).unwrap_or([])
    for first in held {
      let there = held.filter(other => other.dir == first.dir)
      let spot = "`\{first.dir}`, where your worker \{first.id} (\{first.name}) is"
      let rule = "all your workers in one repository edit one directory"
      let fix = "work in `\{first.dir}` (`--dir \{quoted(first.dir)}`), each worker on files of its own; or, once the work there is done, \{closing(there)}"
      if [dir, first.dir].filter(dir => of(dir).is_empty()) is [untold, ..] {
        return never(
          "`\{dir}` cannot be told from a copy of \{spot}, and \{rule}: git finds no first commit in `\{untold}`, which is outside git, has no commit or is a shallow clone",
          "\{fix}. For two repositories at once, both must be in git with a commit and their whole history (`git fetch --unshallow`)",
        )
      }
      if of(dir).any(commit => of(first.dir).contains(commit)) {
        return never(
          "`\{dir}` is in the same repository as \{spot}: \{rule}",
          fix,
        )
      }
    }
  }
  let elsewhere = held.filter(other => {
    other.crew == self.crew && other.dir != dir
  })
  guard elsewhere is [first, ..] else { return None }
  never(
    "the crew `\{self.crew}` is at work in `\{first.dir}` (worker \{first.id}, \{first.name}), and a crew edits one directory: none of it starts in `\{dir}`",
    "give the crew in `\{dir}` a title of its own; or, once the work in `\{first.dir}` is done, \{closing(elsewhere)}",
  )
}

///|
/// The command that gives up the directory of the workers `there`. By their
/// ids: they can be of several crews, and one `take` would bring in is not
/// yet this director's.
fn closing(there : Array[Worker]) -> String {
  let ids = there.map(worker => "--worker \{worker.id}").join(" ")
  "`\{@core.binary} stop \{ids}`, then this again"
}
