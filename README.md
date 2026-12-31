# ringmaster

`ringmaster` is a CLI for an AI agent (the director) to launch and coordinate interactive `codex`, `agy`, `claude`, and `kimi` workers in Rex panes, side by side in one directory of each repository it works in, several repositories at once.

## Install

`brew install sunfmin/tap/ringmaster` (macOS arm64, Linux). It runs its workers in panes of the Rex terminal, so run it from one; `ringmaster doctor` says what is missing.

## Worked example

Start two workers in the current workspace, each on a task it can finish and commit on its own, wait for news, answer a question, and close the panes when done:

```sh
# Launch two workers in one Rex tab, named for the work
ringmaster start --crew 'TOML config' --name parser --task "Add TOML parser" --file parser/
ringmaster start --crew 'TOML config' --name cli    --task "Wire flags"      --file cli/

# Block until either worker finishes, asks a question, or needs attention
ringmaster wait

# Reply to a worker that called `ringmaster ask`
ringmaster tell parser --text "Yes, reject duplicate keys."

# Wait for everyone, handling any questions, then review the reports
ringmaster wait --all
# When both are finished and you need no follow-up
ringmaster stop --worker parser --worker cli
```

To queue many tasks with what each comes after, and leave them to run, use `ringmaster plan`; `ringmaster engines` shows which engine has quota to choose from, and `ringmaster stats` how long each took and how many tokens it used on tasks of a kind.

It needs Rex and at least one engine. `stablehand` is optional: with it, workers run on any of several accounts and their quota is known; without it, or for an engine it keeps no account of, on the engine's own login.

`ringmaster start --role felix/coder` starts a worker under a [rolesmith](https://github.com/sunfmin/rolesmith) role: it reads the role's rules before its task, and the other workers are not given them. `rolesmith` is needed only for this.

Workers report back into the same store using `ringmaster done <worker> --result "..."` or `ringmaster ask <worker> --question "..."`.

`ringmaster wait` delivers each report once. If finished workers still have panes, a successful wait or timeout ends with their names and the exact command to close those panes. A refusal such as `no_engine` omits this reminder. You can send a worker back with `ringmaster tell` until you explicitly stop it.

## Use

Each crew shares Rex tabs of up to four panes. A new worker fills a free spot before opening a tab. New tabs take the first unused name in order, such as `TOML config`, `TOML config 2`, and `TOML config 3`.

`ringmaster list` shows unfinished and queued tasks. **Awaiting review** means a worker reported and its pane is open. The line shows how long ago it reported. Closed reports share one line. Use `ringmaster list --all` for a row per worker in your active crews.

`ringmaster --help` is the manual, and its only copy: it lists every command, and `ringmaster <command> --help` says what one reads, writes, and answers. Every command answers in plain words (`--json` for a program); `ringmaster doctor` checks whether this machine can run it.

See [GLOSSARY.md](GLOSSARY.md) for terms, and [the skill](skills/ringmaster/SKILL.md) for how an agent is routed to the manual.

## Develop

The director reviews the crew's commits, runs `./gate.sh` once and pushes the default branch when the gate is green. Keep work for later in a GitHub issue. See `tide-cli help all` for how to build the tool.

Only when the owner asks for a release, run `sendoff plan ringmaster`. Review the commits, versions, order and any refusals, then run `sendoff run <plan id>`.

## License

[MIT](LICENSE)
