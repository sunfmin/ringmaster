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
]
