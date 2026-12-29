// Where a director's workers may be: in each repository one directory, and
// each crew in one.

///|
/// A worker, there or about to be, as far as where it works goes; about to
/// be inserted, its id is 0.
priv struct Place {
  id : Int64
  name : String
  crew : String
  dir : String
}

///|
fn Worker::place(self : Worker) -> Place {
  let { id, name, crew, dir, .. } = self
  { id, name, crew, dir, }
}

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
/// Writes `put` once the places `entering` reads may be taken by this
/// director's workers, else raises why not. Both are of the one transaction,
/// so of two commands at once that would split a repository or a crew, one is
/// refused. Git is run between transactions, and only for a second directory:
/// what a try finds unread is read, and it is tried again.
async fn[T] Crew::enter(
  self : Crew,
  entering : (@db.Tx) -> Array[Place] raise,
  put : (@db.Tx) -> T raise,
) -> T {
  let commits : Map[String, Array[String]] = Map([])
  for ;; {
    let (entered, _) = self.store.write(dry_run=false, tx => {
      let entering = entering(tx)
      let held = self
        .workers(tx, active)
        .filter(w => !entering.any(place => place.id == w.id))
        .map(w => w.place())
      for place in entering {
        if place.barred(held, commits) is Some(why) {
          return Err(why)
        }
        held.push(place)
      }
      Ok(put(tx))
    })
    match entered {
      Ok(answer) => return answer
      // Raised here: in the transaction it would be called the store's fault.
      Err(Never(error)) => raise error
      Err(Unread(dirs)) =>
        for dir in dirs {
          commits[dir] = first_commits(dir)
        }
    }
  }
}

///|
/// Why no worker may be at this place beside those at `held`, if so, by the
/// first `commits` of each directory.
fn Place::barred(
  self : Place,
  held : Array[Place],
  commits : Map[String, Array[String]],
) -> Barred? {
  let dir = self.dir
  if !held.any(other => other.dir == dir) {
    let dirs = [dir]
    for other in held {
      if !dirs.contains(other.dir) {
        dirs.push(other.dir)
      }
    }
    let unread = dirs.filter(dir => !commits.contains(dir))
    if held is [_, ..] && !unread.is_empty() {
      return Some(Unread(unread))
    }
    let of = dir => commits.get(dir).unwrap_or([])
    for other in dirs[1:] {
      let there = held.filter(place => place.dir == other)
      let first = "`\{other}`, where your worker \{there[0].id} (\{there[0].name}) is"
      let rule = "all your workers in one repository edit one directory"
      let fix = "work in `\{other}` (`--dir \{quoted(other)}`), each worker on files of its own; or, once the work there is done, \{closing(there)}"
      if [dir, other].filter(dir => of(dir).is_empty()) is [untold, ..] {
        return Some(
          Never(
            Refuse(
              Usage,
              message="`\{dir}` cannot be told from a copy of \{first}, and \{rule}: git finds no first commit in `\{untold}`, which is outside git, has no commit or is a shallow clone",
              fix="\{fix}. For two repositories at once, both must be in git with a commit and their whole history (`git fetch --unshallow`)",
            ),
          ),
        )
      }
      if of(dir).any(commit => of(other).contains(commit)) {
        return Some(
          Never(
            Refuse(
              Usage,
              message="`\{dir}` is in the same repository as \{first}: \{rule}",
              fix~,
            ),
          ),
        )
      }
    }
  }
  let elsewhere = held.filter(other => {
    other.crew == self.crew && other.dir != dir
  })
  guard elsewhere is [first, ..] else { return None }
  Some(
    Never(
      Refuse(
        Usage,
        message="the crew `\{self.crew}` is at work in `\{first.dir}` (worker \{first.id}, \{first.name}), and a crew edits one directory: none of it starts in `\{dir}`",
        fix="give the crew in `\{dir}` a title of its own; or, once the work in `\{first.dir}` is done, \{closing(elsewhere)}",
      ),
    ),
  )
}

///|
/// The command that gives up the directory of the workers `there`. By their
/// ids: they can be of several crews, and one `take` would bring in is not
/// yet this director's.
fn closing(there : Array[Place]) -> String {
  let ids = there.map(place => "--worker \{place.id}").join(" ")
  "`\{@core.binary} stop \{ids}`, then this again"
}
