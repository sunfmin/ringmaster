# Glossary

- **Director**: The AI agent (or person) running `ringmaster` to dispatch tasks, wait on worker events, answer questions, and stop panes. It can direct crews in several repositories at once; in each repository all its workers edit one directory.
- A **crew** is the group of workers started under one `--crew` title, all in one directory while it is active.
- A **tab** in Rex holds up to four worker panes. New workers fill gaps in their crew's tabs first. A new tab takes the first unused title in the series `<crew>`, `<crew> 2`, `<crew> 3` and so on.
- An **active crew** has an unfinished task or an open pane. `ringmaster list` groups its finished workers with closed panes on one line. `--all` lists them individually.
- **Worker**: One interactive `codex`, `agy`, `claude`, or `kimi` session, launched through `stablehand` where there is one, tracked by numeric id, name, account, main files, and state (`working`, `done`, `asking`, `blocked`, `silent`, `exited`, `limited`, `stopped`, or `queued`).
- A worker **awaiting review** has reported and still has a pane for follow-up. It counts as `done` for dependencies and JSON, just like a worker whose report the director has read and whose pane is closed.
- A **pane** is a Rex block hosting one worker's terminal session, created by `rex window new` or `rex split` and removed by `rex block close`.
- An **event** is a worker update delivered once by `ringmaster wait`, such as reporting `done`, asking via `ask`, going silent, hitting a usage limit, becoming blocked, or exiting. Successful waits and timeouts repeat the reminder for open reports and the command to close their panes. Refusals omit it.
- **Brief**: The prompt passed to a worker on startup (`--task` or `--task-file`), with any `--file` paths it is mainly responsible for, no fence, and the rules of the crew: any worker may edit any file its task needs, and each commits its own work.
- **Plan**: Tasks given to `ringmaster plan` at once, each naming those it comes **after**; the store is its only copy once queued.
- **Queued**: A task with no pane yet, started by a running `wait` as soon as all it comes after are `done`.
- **Choice**: An engine, with a model if any (`claude/opus`), a task may run on; the director gives them in order of preference.
- **Run**: One engine's go at a task, with its time at work and its tokens; a task handed over or retried has several.
- **Role**: What an agent of one kind of work must know, kept by `rolesmith`; a worker started with `--role` is told to read its files, installed for that worker alone, before its task.
- **Kind**: A word for what sort of task it is (`tests`, `bugfix`), within which `ringmaster stats` compares runs.
