///|
/// The store's migration steps, in order: step `n` takes it from
/// `user_version` `n - 1` to `n`, each in a transaction of its own, run as
/// the store is opened (`tide-cli help database`). Only ever appended: a
/// released step is never edited, since stores past it never run it again.
/// The runtime keeps its own tables, `changes` and `store_config`, beside
/// these.
pub let migrations : Array[String] = [
  (
    #|CREATE TABLE workers (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  director TEXT NOT NULL,
    #|  name TEXT NOT NULL,
    #|  engine TEXT NOT NULL,
    #|  model TEXT,
    #|  account TEXT,
    #|  dir TEXT NOT NULL,
    #|  block TEXT NOT NULL,
    #|  files TEXT NOT NULL,
    #|  task TEXT NOT NULL,
    #|  state TEXT NOT NULL,
    #|  result TEXT,
    #|  told INTEGER NOT NULL DEFAULT 0,
    #|  nudged INTEGER NOT NULL DEFAULT 0,
    #|  idle_since INTEGER,
    #|  started_at INTEGER NOT NULL
    #|);
    #|CREATE TABLE locks (name TEXT PRIMARY KEY, until INTEGER NOT NULL);
  ),
  "ALTER TABLE workers ADD COLUMN crew TEXT NOT NULL DEFAULT ''",
  "ALTER TABLE workers ADD COLUMN pressed_at INTEGER NOT NULL DEFAULT 0; ALTER TABLE workers ADD COLUMN presses INTEGER NOT NULL DEFAULT 0;",
  (
    #|ALTER TABLE workers ADD COLUMN wish TEXT NOT NULL DEFAULT '';
    #|CREATE TABLE needs (
    #|  worker INTEGER NOT NULL,
    #|  need INTEGER NOT NULL,
    #|  PRIMARY KEY (worker, need)
    #|);
    #|CREATE TABLE answers (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  worker INTEGER NOT NULL,
    #|  question TEXT NOT NULL,
    #|  answer TEXT NOT NULL,
    #|  at INTEGER NOT NULL
    #|);
  ),
  (
    #|ALTER TABLE workers ADD COLUMN kind TEXT NOT NULL DEFAULT '';
    #|ALTER TABLE workers ADD COLUMN created_at INTEGER NOT NULL DEFAULT 0;
    #|CREATE TABLE runs (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  worker INTEGER NOT NULL,
    #|  engine TEXT NOT NULL,
    #|  account TEXT,
    #|  asked TEXT,
    #|  model TEXT,
    #|  effort TEXT,
    #|  started_at INTEGER NOT NULL,
    #|  resumed_at INTEGER NOT NULL,
    #|  ended_at INTEGER,
    #|  working_ms INTEGER NOT NULL DEFAULT 0,
    #|  rounds INTEGER NOT NULL DEFAULT 0,
    #|  outcome TEXT NOT NULL,
    #|  session TEXT,
    #|  calls INTEGER,
    #|  input INTEGER,
    #|  cached INTEGER,
    #|  written INTEGER,
    #|  output INTEGER
    #|);
    #|CREATE INDEX runs_worker ON runs (worker);
  ),
  // What an edit changed, in words, and the task's text before it when that
  // did.
  (
    #|CREATE TABLE edits (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  worker INTEGER NOT NULL,
    #|  what TEXT NOT NULL,
    #|  task TEXT,
    #|  at INTEGER NOT NULL
    #|);
  ),
  // A revision can arrive after the run ended. Use the last report
  // change while it survives, then the run's end for pruned history.
  (
    #|ALTER TABLE workers ADD COLUMN reported_at INTEGER;
    #|WITH reports(worker, at) AS (
    #|  SELECT CAST(id AS INTEGER), MAX(unixepoch(at, 'subsec')) FROM changes
    #|  WHERE kind = 'worker' AND "to" ->> 'state' = 'done'
    #|    AND ("from" ->> 'state' IS NOT 'done' OR "from" ->> 'result' IS NOT "to" ->> 'result')
    #|  GROUP BY id
    #|)
    #|UPDATE workers SET reported_at = COALESCE(
    #|  (SELECT CAST(round(at * 1000) AS INTEGER) FROM reports WHERE worker = workers.id),
    #|  (SELECT ended_at FROM runs WHERE worker = workers.id ORDER BY id DESC LIMIT 1)
    #|) WHERE state = 'done';
  ),
]
