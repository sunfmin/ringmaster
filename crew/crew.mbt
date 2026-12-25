///|
/// An interactive coding-agent engine `ringmaster` can drive.
#derive(Eq, Debug)
pub(all) enum Engine {
  Codex
  Agy
  Claude
}

///|
/// Parses an engine name (`"codex"`, `"agy"`, `"claude"`, or `"claude-code"`).
pub fn Engine::parse(name : String) -> Engine? {
  match name {
    "codex" => Some(Codex)
    "agy" => Some(Agy)
    "claude" | "claude-code" => Some(Claude)
    _ => None
  }
}

///|
/// The engine's short name and executable name.
pub fn Engine::name(self : Engine) -> String {
  match self {
    Codex => "codex"
    Agy => "agy"
    Claude => "claude"
  }
}

///|
/// The account kind name used by `stablehand`.
pub fn Engine::account_kind(self : Engine) -> String {
  match self {
    Codex => "codex"
    Agy => "agy"
    Claude => "claude-code"
  }
}

///|
/// Interactive command-line arguments with `prompt` as the last argument.
pub fn Engine::argv(
  self : Engine,
  model~ : String?,
  prompt~ : String,
) -> Array[String] {
  let args : Array[String] = []
  match self {
    Codex => {
      args.push("codex")
      args.push("--dangerously-bypass-approvals-and-sandbox")
      if model is Some(m) && !m.is_empty() {
        args.push("-m")
        args.push(m)
      }
      args.push(prompt)
    }
    Agy => {
      args.push("agy")
      args.push("--dangerously-skip-permissions")
      if model is Some(m) && !m.is_empty() {
        args.push("--model")
        args.push(m)
      }
      args.push("-i")
      args.push(prompt)
    }
    Claude => {
      args.push("claude")
      args.push("--dangerously-skip-permissions")
      if model is Some(m) && !m.is_empty() {
        args.push("--model")
        args.push(m)
      }
      args.push(prompt)
    }
  }
  args
}

///|
/// Extracts the state from Rex's `program_status` JSON: the state of the
/// record with no/empty `id`, else the first record's state, else `None`.
pub fn status(json : Json) -> String? {
  guard json is Object(obj) && obj.get("records") is Some(Array(records)) else {
    return None
  }
  let mut first_state : String? = None
  for rec in records {
    if rec is Object(r) && r.get("state") is Some(String(state)) {
      if first_state is None {
        first_state = Some(state)
      }
      match r.get("id") {
        None | Some(Null) | Some(String("")) => return Some(state)
        _ => ()
      }
    }
  }
  first_state
}

///|
/// Wraps `text` in a bracketed paste sequence after stripping any embedded ESC.
pub fn pasted(text : String) -> String {
  let buf = StringBuilder()
  buf.write_string("\u{1b}[200~")
  for c in text {
    if c != '\u{1b}' {
      buf.write_char(c)
    }
  }
  buf.write_string("\u{1b}[201~")
  buf.to_string()
}

///|
/// A recognized start-up dialog and the Rex key names that dismiss it.
#derive(Eq, Debug)
pub(all) struct Dialog {
  name : String
  keys : Array[String]
}

///|
fn is_whitespace(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

///|
fn trim_right(s : String) -> String {
  let chars = s.to_array()
  let mut end = chars.length()
  while end > 0 && is_whitespace(chars[end - 1]) {
    end -= 1
  }
  if end == chars.length() {
    s
  } else {
    let buf = StringBuilder()
    for i = 0; i < end; i = i + 1 {
      buf.write_char(chars[i])
    }
    buf.to_string()
  }
}

///|
fn trim_left(s : String) -> String {
  let chars = s.to_array()
  let mut start = 0
  while start < chars.length() && is_whitespace(chars[start]) {
    start += 1
  }
  if start == 0 {
    s
  } else {
    let buf = StringBuilder()
    for i = start; i < chars.length(); i = i + 1 {
      buf.write_char(chars[i])
    }
    buf.to_string()
  }
}

///|
fn last_non_empty_lines(screen : String, n : Int32) -> Array[String] {
  if n <= 0 {
    return []
  }
  let non_empty : Array[String] = []
  for part in screen.split("\n") {
    let line = trim_right(part.to_owned())
    if !line.is_empty() {
      non_empty.push(line)
    }
  }
  let total = non_empty.length()
  if total <= n {
    non_empty
  } else {
    let result : Array[String] = []
    for i = total - n; i < total; i = i + 1 {
      result.push(non_empty[i])
    }
    result
  }
}

///|
fn leading_spaces(s : String) -> Int32 {
  let mut n = 0
  for c in s {
    if c == ' ' || c == '\t' {
      n += 1
    } else {
      break
    }
  }
  n
}

///|
fn is_selected_line(line : String) -> Bool {
  let t = trim_left(line)
  t.has_prefix(">") || t.has_prefix("❯") || t.has_prefix("›")
}

///|
fn strip_selection_marker(line : String) -> String {
  let t = trim_left(line)
  let chars = t.to_array()
  if chars.length() > 0 &&
    (chars[0] == '>' || chars[0] == '❯' || chars[0] == '›') {
    let mut i = 1
    while i < chars.length() && is_whitespace(chars[i]) {
      i += 1
    }
    let buf = StringBuilder()
    while i < chars.length() {
      buf.write_char(chars[i])
      i += 1
    }
    buf.to_string()
  } else {
    t
  }
}

///|
fn is_numbered_option(line : String) -> Bool {
  let s = strip_selection_marker(line)
  let chars = s.to_array()
  let mut i = 0
  while i < chars.length() && chars[i] >= '0' && chars[i] <= '9' {
    i += 1
  }
  i > 0 && i + 1 < chars.length() && chars[i] == '.' && chars[i + 1] == ' '
}

///|
fn find_dialog(
  lines : Array[String],
  name : String,
  is_prompt : (String) -> Bool,
  is_target : (String) -> Bool,
) -> (Int32, Dialog)? {
  let mut prompt_idx = -1
  for i = 0; i < lines.length(); i = i + 1 {
    if is_prompt(lines[i]) {
      prompt_idx = i
    }
  }
  if prompt_idx < 0 {
    return None
  }
  let mut target_idx = -1
  let mut selected_idx = -1
  for i = prompt_idx + 1; i < lines.length(); i = i + 1 {
    if target_idx < 0 && is_target(lines[i]) {
      target_idx = i
    }
    if selected_idx < 0 && is_selected_line(lines[i]) {
      selected_idx = i
    }
  }
  if target_idx < 0 || selected_idx < 0 {
    return None
  }
  let keys : Array[String] = []
  if selected_idx != target_idx {
    let lo = if selected_idx < target_idx { selected_idx } else { target_idx }
    let hi = if selected_idx < target_idx { target_idx } else { selected_idx }
    let numbered = is_numbered_option(lines[selected_idx]) &&
      is_numbered_option(lines[target_idx])
    let target_indent = leading_spaces(lines[target_idx])
    let mut steps = 1
    for i = lo + 1; i < hi; i = i + 1 {
      let is_opt = if numbered {
        is_numbered_option(lines[i]) &&
        leading_spaces(lines[i]) <= target_indent
      } else {
        leading_spaces(lines[i]) <= target_indent
      }
      if is_opt {
        steps += 1
      }
    }
    let dir = if selected_idx < target_idx { "down" } else { "up" }
    for _i = 0; _i < steps; _i = _i + 1 {
      keys.push(dir)
    }
  }
  keys.push("enter")
  Some((prompt_idx, { name, keys, }))
}

///|
/// Detects a known start-up dialog in the last 30 non-empty lines of `screen`.
pub fn dialog(screen : String) -> Dialog? {
  let lines = last_non_empty_lines(screen, 30)
  let trust = find_dialog(
    lines,
    "trust",
    line => {
      line.contains("Do you trust the contents of this project?") ||
      line.contains("Trust this folder?")
    },
    line => {
      line.contains("Yes, I trust this folder") ||
      line.contains("Trust and continue")
    },
  )
  let model = find_dialog(
    lines,
    "model",
    line => line.contains("Approaching rate limits"),
    line => {
      line.contains("Keep current model") &&
      !line.to_lower().contains("never show again")
    },
  )
  match (trust, model) {
    (Some((ti, td)), Some((mi, md))) =>
      if mi > ti {
        Some(md)
      } else {
        Some(td)
      }
    (Some((_, td)), None) => Some(td)
    (None, Some((_, md))) => Some(md)
    (None, None) => None
  }
}

///|
/// Whether the last 15 non-empty lines indicate quota exhaustion.
pub fn limited(screen : String) -> Bool {
  let lines = last_non_empty_lines(screen, 15)
  if lines.is_empty() {
    return false
  }
  let buf = StringBuilder()
  for i = 0; i < lines.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(' ')
    }
    for c in trim_left(lines[i]).to_lower() {
      if c == '’' {
        buf.write_char('\'')
      } else {
        buf.write_char(c)
      }
    }
  }
  let text = buf.to_string()
  let needles = [
    "hit your usage limit", "usage limit reached", "you've hit your limit", "hit your session limit",
    "hit your weekly limit", "quota exceeded", "quota reached", "resource_exhausted",
    "out of credits",
  ]
  for needle in needles {
    if text.contains(needle) {
      return true
    }
  }
  false
}

///|
/// Returns the last `n` non-empty lines of `screen`, right-trimmed.
pub fn tail(screen : String, n : Int32) -> String {
  last_non_empty_lines(screen, n).join("\n")
}

///|
/// Chooses the largest pane `(id, columns, rows)` and split direction
/// (`"right"` when `columns * 2 > rows * 5`, else `"below"`).
pub fn place(panes : Array[(String, Int32, Int32)]) -> (String, String)? {
  if panes.is_empty() {
    return None
  }
  let mut best_id = panes[0].0
  let mut best_cols = panes[0].1
  let mut best_rows = panes[0].2
  let mut best_area = best_cols * best_rows
  for i = 1; i < panes.length(); i = i + 1 {
    let (id, cols, rows) = panes[i]
    let area = cols * rows
    if area > best_area {
      best_id = id
      best_cols = cols
      best_rows = rows
      best_area = area
    }
  }
  let dir = if best_cols * 2 > best_rows * 5 { "right" } else { "below" }
  Some((best_id, dir))
}

///|
fn normalize_path(path : String) -> String {
  if path.is_empty() {
    return ""
  }
  let chars = path.to_array()
  let mut start = 0
  let mut end = chars.length()
  while start + 1 < end && chars[start] == '.' && chars[start + 1] == '/' {
    start += 2
  }
  while end > start + 1 && chars[end - 1] == '/' {
    end -= 1
  }
  if start >= end {
    return "."
  }
  if start == 0 && end == chars.length() {
    path
  } else {
    let buf = StringBuilder()
    for i = start; i < end; i = i + 1 {
      buf.write_char(chars[i])
    }
    buf.to_string()
  }
}

///|
fn paths_overlap(a : String, b : String) -> Bool {
  if a.is_empty() || b.is_empty() {
    return false
  }
  if a == b {
    return true
  }
  if a == "." {
    return !b.has_prefix("/")
  }
  if b == "." {
    return !a.has_prefix("/")
  }
  if a == "/" {
    return b.has_prefix("/")
  }
  if b == "/" {
    return a.has_prefix("/")
  }
  b.has_prefix(a + "/") || a.has_prefix(b + "/")
}

///|
/// Returns entries of `mine` that equal or share a directory prefix with any
/// entry of `theirs`, ignoring leading `"./"` and trailing `"/"`.
pub fn overlap(mine : Array[String], theirs : Array[String]) -> Array[String] {
  let norm_theirs = theirs.map(normalize_path)
  let result : Array[String] = []
  for m in mine {
    let nm = normalize_path(m)
    if norm_theirs.iter().any(nt => paths_overlap(nm, nt)) {
      result.push(m)
    }
  }
  result
}
