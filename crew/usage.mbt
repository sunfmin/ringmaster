///|
/// What a run used, as its engine's own record of the session says. `input`
/// counts what was read anew alone, `cached` what the cache gave, `written`
/// what was put in it: the same for each engine, whatever its record counts.
#derive(Eq, Debug)
pub(all) struct Usage {
  model : String?
  effort : String?
  calls : Int64
  input : Int64
  cached : Int64
  written : Int64
  output : Int64
}

///|
/// Reads the record of a session on `engine`, its JSON lines; `None` when it
/// says nothing of usage.
pub fn Engine::usage(self : Engine, record : String) -> Usage? {
  let key = match self {
    Codex => "token_count"
    Agy => "\"output_tokens\""
    Claude => "\"usage\""
    Kimi => "\"inputOther\""
  }
  let mut model = None
  let mut effort = None
  let mut calls = 0L
  // By the message each is of: Claude Code writes one again as it grows.
  let used : Map[String, (Int64, Int64, Int64, Int64)] = Map([])
  for line in record.split("\n") {
    if !line.contains(key) && !(self is Codex && line.contains("turn_context")) {
      continue
    }
    let json = @json.parse(line) catch { _ => continue }
    match (self, json) {
      (Codex, { "type": "turn_context", "payload": payload, .. }) => {
        model = named(payload, "model")
        effort = named(payload, "effort")
      }
      (
        Codex,
        {
          "payload": {
            "type": "token_count",
            "info": { "total_token_usage": total, .. },
            ..
          },
          ..
        },
      ) => {
        // Each states the whole so far, what the cache gave in its input.
        calls += 1
        let cached = count(total, "cached_input_tokens")
        let written = count(total, "cache_write_input_tokens")
        used["all"] = (
          count(total, "input_tokens") - cached - written,
          cached,
          written,
          count(total, "output_tokens"),
        )
      }
      (Agy, { "source": "MODEL", .. }) => {
        model = named(json, "model")
        calls += 1
        used[calls.to_string()] = (
          count(json, "input_tokens"),
          count(json, "cache_read_tokens"),
          0,
          count(json, "output_tokens"),
        )
      }
      (
        Claude,
        { "message": { "id": String(id), "usage": usage, .. } as message, .. },
      ) => {
        let name = named(message, "model")
        if name == Some("<synthetic>") {
          continue
        }
        if model is None {
          model = name
        }
        if !used.contains(id) {
          calls += 1
        }
        used[id] = (
          count(usage, "input_tokens"),
          count(usage, "cache_read_input_tokens"),
          count(usage, "cache_creation_input_tokens"),
          count(usage, "output_tokens"),
        )
      }
      (Kimi, { "type": "usage.record", "usage": usage, .. }) => {
        if model is None {
          model = named(json, "model")
        }
        calls += 1
        used[calls.to_string()] = (
          count(usage, "inputOther"),
          count(usage, "inputCacheRead"),
          count(usage, "inputCacheCreation"),
          count(usage, "output"),
        )
      }
      // It repeats the usage of one request, and alone says the effort.
      (Kimi, { "event": event, .. }) =>
        if effort is None {
          effort = named(event, "thinkingEffort")
        }
      _ => ()
    }
  }
  guard !used.is_empty() else { return None }
  let mut sum = (0L, 0L, 0L, 0L)
  for _, one in used {
    sum = (sum.0 + one.0, sum.1 + one.1, sum.2 + one.2, sum.3 + one.3)
  }
  let (input, cached, written, output) = sum
  Some({ model, effort, calls, input, cached, written, output, })
}

///|
/// The number `json` has as `name`; 0 when none.
fn count(json : Json, name : String) -> Int64 {
  if json is Object(fields) && fields.get(name) is Some(Number(n, ..)) {
    n.to_int64()
  } else {
    0
  }
}

///|
/// The text `json` has as `name`.
fn named(json : Json, name : String) -> String? {
  match text(json, name) {
    "" => None
    text => Some(text)
  }
}

///|
/// The line a prompt opens with, by which its session is found.
pub fn opening(key : String) -> String {
  "ringmaster run \{key}:"
}

///|
/// What only the record of the session given the prompt that opens so holds:
/// the prompt at the start of a text. One that merely shows it does not.
pub fn openings(key : String) -> Array[String] {
  ["\"\{opening(key)}", "<USER_REQUEST>\\n\{opening(key)}"]
}

///|
/// The runs, each a row of `stats`, by what they ran on and the kind of
/// their task: how many ended how, and the medians of their time and tokens.
/// The quickest first within a kind.
pub fn compare(runs : Array[Json]) -> Array[Json] {
  let groups : Map[String, Array[Json]] = Map([])
  for run in runs {
    let key = "\{text(run, "kind")}\n\{ran_on(run)}"
    groups.get_or_init(key, () => []).push(run)
  }
  let rows = []
  for _, group in groups {
    let done = group.filter(run => text(run, "outcome") == "done")
    let measured = done.filter(run => run is { "output": Number(_, ..), .. })
    let seconds = median(done.map(run => count(run, "seconds")))
    rows.push(
      (
        text(group[0], "kind"),
        seconds,
        (
          {
            "kind": Json::string(text(group[0], "kind")),
            "on": Json::string(ran_on(group[0])),
            "runs": Json::number(group.length().to_double()),
            "done": Json::number(done.length().to_double()),
            "seconds": Json::number(seconds.to_double()),
            "measured": Json::number(measured.length().to_double()),
            "new_tokens": Json::number(
              median(measured.map(new_tokens)).to_double(),
            ),
            "cached_tokens": Json::number(
              median(measured.map(run => count(run, "cached"))).to_double(),
            ),
          } : Json),
      ),
    )
  }
  rows.sort_by((a, b) => {
    let by = a.0.compare(b.0)
    if by == 0 {
      a.1.compare(b.1)
    } else {
      by
    }
  })
  rows.map(row => row.2)
}

///|
/// The engine and the model the run used.
fn ran_on(run : Json) -> String {
  let effort = text(run, "effort")
  let effort = if effort == "" { "" } else { " \{effort}" }
  match text(run, "model") {
    "" => text(run, "engine")
    model => "\{text(run, "engine")}/\{model}\{effort}"
  }
}

///|
/// The tokens a run used that no cache gave.
fn new_tokens(run : Json) -> Int64 {
  count(run, "input") + count(run, "written") + count(run, "output")
}

///|
/// The middle one of `numbers`, the mean of the two of an even count; 0 of
/// none.
fn median(numbers : Array[Int64]) -> Int64 {
  let sorted = numbers.copy()
  sorted.sort()
  let n = sorted.length()
  if n == 0 {
    0
  } else if n % 2 == 1 {
    sorted[n / 2]
  } else {
    (sorted[n / 2 - 1] + sorted[n / 2]) / 2
  }
}
