// Where a director's workers may be: in each repository one directory, and
// each crew in one.

///|
/// Holds of a worker that keeps its director in its directory: its task is
/// unfinished, or it is done with a pane that can be told more.
let active : String = "state NOT IN ('stopped', 'exited') AND (state != 'done' OR block != '')"

///|
/// The first commits of the repository `dir` is in: what its worktrees,
/// clones and copies share, whatever their remotes and later commits, and
/// two repositories begun apart do not. When they cannot be told, why, and
/// what mends that.
async fn first_commits(dir : String) -> Result[Array[String], (String, String)] {
  let git = async fn(args : Array[String]) -> Result[String, String] {
    match run("git", ["-C", dir, ..args]) {
      Some({ code: 0, out, .. }) => Ok(out.trim().to_owned())
      Some({ err, .. }) => Err(err.trim().to_owned())
      None => Err("`git` is not on PATH")
    }
  }
  match git(["rev-parse", "--is-shallow-repository"]) {
    Ok("true") =>
      return Err(
        (
          "is a shallow clone, without its first commits",
          "`git -C \{quoted(dir)} fetch --unshallow`",
        ),
      )
    Ok(_) => ()
    Err(why) if why.contains("not a git repository") =>
      return Err(
        (
          "is outside git",
          "if it is no copy, `git init \{quoted(dir)}` and commit there",
        ),
      )
    Err(why) => return Err(("cannot be read by git: \{why}", "mend that"))
  }
  match git(["rev-list", "--max-parents=0", "--all"]) {
    Ok("") => Err(("has no commit", "make a first commit in `\{dir}`"))
    Ok(commits) =>
      Ok(commits.split("\n").map(commit => commit.to_owned()).collect())
    Err(why) => Err(("cannot be read by git: \{why}", "mend that"))
  }
}

///|
/// Why a place cannot be taken as things stand.
priv enum Barred {
  /// The first commits of these directories decide, and are not read yet.
  Unread(Array[String])
  /// Never while `there` are active: what is wrong, and what mends it beside
  /// ending them.
  Never(String, mend~ : Array[String], there~ : Array[Worker])
}

///|
/// Writes `put` if this director's workers may all be where it leaves them,
/// else writes nothing and raises why not. Those it makes active are checked
/// against the rest in its own transaction, so of two commands at once that
/// would split a repository or a crew, one is refused. Git is run between
/// transactions, and only for a second directory: what a try finds unread is
/// read, and `put` is tried again, so it does nothing outside the store.
/// Only a command `placing` its workers, by `--dir` and `--crew`, is told to
/// give others.
async fn[T] Crew::enter(
  self : Crew,
  placing~ : Bool = false,
  put : (@db.Tx) -> T raise,
) -> T {
  let commits : Map[String, Result[Array[String], (String, String)]] = Map([])
  for ;; {
    let mut barred : Barred? = None
    try {
      let (answer, _) = self.store.write(dry_run=false, tx => {
        let held = self.workers(tx, active)
        let answer = put(tx)
        for worker in self.workers(tx, active) {
          if !held.any(other => other.id == worker.id) {
            barred = worker.barred(held, commits, placing~)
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
          Some(Never(message, mend~, there~)) => {
            let done = "once the work in `\{there[0].dir}` is done, `\{self.stopping(there)}`, then this again"
            raise Refuse(Usage, message~, fix=[..mend, done].join("; or, "))
          }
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
  commits : Map[String, Result[Array[String], (String, String)]],
  placing~ : Bool,
) -> Barred? {
  let dir = self.dir
  if !held.any(other => other.dir == dir) {
    let unread = held
      .map(other => [dir, other.dir])
      .flatten()
      .filter(dir => !commits.contains(dir))
    if !unread.is_empty() {
      return Some(Unread(unread))
    }
    for first in held {
      let there = held.filter(other => other.dir == first.dir)
      let spot = "`\{first.dir}`, where your worker \{first.id} (\{first.name}) is"
      let rule = "all your workers in one repository edit one directory"
      let mend = if placing {
        [
          "work in `\{first.dir}` (`--dir \{quoted(first.dir)}`), each worker on files of its own",
        ]
      } else {
        []
      }
      let untold = (which, why : (String, String)) => {
        Never(
          "`\{dir}` cannot be told from a copy of \{spot}, and \{rule}: `\{which}` \{why.0}",
          mend=[..mend, "\{why.1}, then this again"],
          there~,
        )
      }
      match (commits[dir], commits[first.dir]) {
        (Ok(ours), Ok(theirs)) =>
          if ours.any(commit => theirs.contains(commit)) {
            return Some(
              Never(
                "`\{dir}` is in the same repository as \{spot}: \{rule}",
                mend~,
                there~,
              ),
            )
          }
        (Err(why), _) => return Some(untold(dir, why))
        (_, Err(why)) => return Some(untold(first.dir, why))
      }
    }
  }
  let elsewhere = held.filter(other => {
    other.crew == self.crew && other.dir != dir
  })
  guard elsewhere is [first, ..] else { return None }
  Some(
    Never(
      "the crew `\{self.crew}` is at work in `\{first.dir}` (worker \{first.id}, \{first.name}), and a crew edits one directory: none of it starts in `\{dir}`",
      mend=if placing {
        ["give the crew in `\{dir}` a title of its own"]
      } else {
        []
      },
      there=elsewhere,
    ),
  )
}

///|
/// The command that closes `workers`. By their ids: they can be of several
/// crews, and one `take` would bring in is not yet this director's.
fn Crew::stopping(self : Crew, workers : Array[Worker]) -> String {
  self.command("stop \{workers.map(w => "--worker \{w.id}").join(" ")}")
}
