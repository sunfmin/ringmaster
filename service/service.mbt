///|
/// Answers every command: the one function the binary carries a `Request` to.
/// It opens the store at `db` on this machine, migrating it, answers the
/// request from it, Rex and stablehand, and holds nothing after.
pub async fn handle(request : @core.Request, db~ : String) -> @core.Answer {
  try {
    let store = open(db)
    defer store.close()
    let crew = { store, db, director: director(), }
    match request {
      Doctor => Doctor(findings=FixedArray::from_array(doctor()))
      Changes(since~) => {
        let (changes, cursor) = store.changes(since)
        Changes(
          changes=FixedArray::from_array(
            changes.map(change => change.stringify()),
          ),
          cursor~,
        )
      }
      Db(Export) => Exported(store=store.dump().stringify())
      Start(
        crew=title,
        name~,
        task~,
        task_file~,
        engine~,
        file~,
        dir~,
        after~,
        kind~,
        role~,
      ) => {
        let engines = choices(engine)
        let task = text(task, task_file, "--task", "--task-file")
        crew.start(
          title,
          {
            name,
            files: file,
            after,
            engines,
            kind: kind.unwrap_or(""),
            roles: role,
            task,
          },
          dir,
        )
      }
      Plan(crew=title, plan_file~, dir~) =>
        crew.plan(
          title,
          text(None, Some(plan_file), "--plan-file", "--plan-file"),
          dir,
        )
      Edit(
        worker~,
        task~,
        task_file~,
        file~,
        after~,
        no_after~,
        engine~,
        kind~,
        role~,
      ) => {
        if no_after && !after.is_empty() {
          raise Refuse(
            Usage,
            message="`--after` and `--no-after` do not go together",
            fix="give one of them",
          )
        }
        crew.edit(worker, {
          task: if task is None && task_file is None {
            None
          } else {
            Some(text(task, task_file, "--task", "--task-file"))
          },
          files: file,
          after: if no_after || !after.is_empty() {
            Some(after)
          } else {
            None
          },
          engines: engine,
          kind,
          roles: role,
        })
      }
      Retry(worker~, engine~) => crew.retry(worker, engine)
      Take(crew=title) => crew.take(title)
      Log(crew=title) => crew.log(title)
      Stats(crew=title, kind~) => crew.stats(title, kind)
      Engines => said({ "engines": Json::array(crew.engines()) })
      Wait(worker~, all~, timeout~) => crew.wait(worker, all~, timeout~)
      Tell(worker~, text=words, text_file~) =>
        crew.tell(worker, text(words, text_file, "--text", "--text-file"))
      List(all~) => {
        crew.tend_all()
        crew.list(all~)
      }
      Show(worker~) => {
        let worker = crew.find(worker)
        crew.tend(worker)
        let worker = crew.get(worker.id)
        let json = crew.json(worker)
        if json is Object(fields) {
          fields["task"] = Json::string(worker.task)
          fields["screen"] = Json::string(@crew.tail(screen(worker.block), 40))
        }
        said(json)
      }
      Stop(worker~, crew=title, all~) => crew.stop(worker, crew=title, all~)
      Done(worker~, result~, result_file~) =>
        crew.report(
          worker,
          "done",
          text(result, result_file, "--result", "--result-file"),
        )
      Ask(worker~, question~, question_file~) =>
        crew.report(
          worker,
          "asking",
          text(question, question_file, "--question", "--question-file"),
        )
    }
  } catch {
    error => refused(error, db)
  }
}

///|
/// Opens the store at `db`. SQLite answers busy at once, whatever the busy
/// timeout, when several processes first turn a new store to WAL, as workers
/// started in parallel do: tried again for 5 s.
async fn open(db : String) -> @db.Store {
  for tries = 0; ; tries = tries + 1 {
    return @db.open(db, migrations=@core.migrations) catch {
      @db.Failed(why) if tries < 100 &&
        (why.contains("BUSY") || why.contains("locked")) => {
        @async.sleep(50)
        continue
      }
      error => raise error
    }
  }
}

///|
/// Why a command of the crew refused.
priv suberror Refuse {
  Refuse(@core.Refusal, message~ : String, fix~ : String)
}

///|
/// The answer refusing for `error`, the store at `db`.
fn refused(error : Error, db : String) -> @core.Answer {
  match error {
    Refuse(code, message~, fix~) => @core.Answer::refuse(code, message, fix)
    @db.Newer(version~, known~) =>
      @core.Answer::refuse(
        StoreNewer,
        "the store `\{db}` is at version \{version}; this `\{@core.binary}` knows up to \{known}",
        "upgrade `\{@core.binary}`: an older one never writes it",
      )
    @db.Expired(since~) =>
      @core.Answer::refuse(
        CursorExpired,
        "the changes after the cursor `\{since}` are no longer kept",
        "read the store whole again, then follow on from the cursor it answers",
      )
    @db.NotACursor(since) =>
      @core.Answer::usage(
        "`\{since}` is not a cursor `\{@core.binary}` handed out",
      )
    @db.Failed(why) =>
      @core.Answer::refuse(
        BadStore,
        "the store `\{db}` cannot be opened, read or written: \{why}",
        "check its directory is writable, or point `--db` at another file",
      )
    error =>
      @core.Answer::refuse(
        BadStore,
        "the store `\{db}` cannot be read or written: \{error}",
        "check its directory is writable, or point `--db` at another file",
      )
  }
}

///|
/// The answer that is `json`.
fn said(json : Json) -> @core.Answer {
  Crew(json=json.stringify())
}

///|
/// A text given as itself or as a file (`-` for stdin), named `flag` and
/// `file_flag`: exactly one of them, and not empty.
async fn text(
  words : String?,
  file : String?,
  flag : String,
  file_flag : String,
) -> String {
  let text = match (words, file) {
    (Some(words), None) => words
    (None, Some("-")) => @utf8.decode_lossy(@stdio.stdin.read_all())
    (None, Some(path)) =>
      @fs.read_text(path) catch {
        error =>
          raise Refuse(
            Usage,
            message="`\{file_flag} \{path}` cannot be read: \{error}",
            fix="give a file that is there, or `-` for stdin",
          )
      }
    _ =>
      raise Refuse(
        Usage,
        message="give one of `\{flag}` and `\{file_flag}`",
        fix="use `\{file_flag} -` with a quoted heredoc for a long text",
      )
  }
  if text.trim().is_empty() {
    raise Refuse(
      Usage,
      message="the text is empty",
      fix="say it with `\{flag}` or `\{file_flag}`",
    )
  }
  text.trim().to_owned()
}
