#!/usr/bin/env bash
set -euo pipefail

# Append Homebrew, npm global bin, and ChatGPT desktop codex-cli paths as fallbacks in GUI shells
export PATH="${PATH}:/opt/homebrew/bin:/usr/local/bin:${HOME}/.npm-global/bin:${HOME}/.codex/packages/standalone/current/bin:/Applications/ChatGPT.app/Contents/Resources/codex-cli/codex-path:/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_MD_PATH="${SCRIPT_DIR}/../SKILL.md"
RULES_MD_PATH="${SCRIPT_DIR}/../../../rules/AGENTS.md"
CODEX_DIR="${CODEX_HOME:-${HOME}/.codex}"
CONFIG_FILE="${CODEX_DIR}/config.toml"
CACHE_FILE="${CODEX_DIR}/models_cache.json"

# Shared remote strategy runs before any local cd, test -d, or CLI lookup.
if command -v node >/dev/null 2>&1; then
  remote_rc=0
  node "${SCRIPT_DIR}/remote-runner.mjs" "$@" || remote_rc=$?
  if [[ "$remote_rc" != 200 ]]; then exit "$remote_rc"; fi
else
  if [[ " $* " == *remote://* || " $* " == *--project-key* ]]; then
    echo "ERROR: Node.js is required for remote project execution." >&2
    exit 127
  fi
  # Preserve Node-free local workflows; inspect only a requested binding.
  if [[ -f "${CODEX_DIR}/antigravity-codex-status.json" ]] && [[ " $* " == *--conv-id* || " $* " == *--run-id* || -n "${CODEX_CONV_ID:-}" ]]; then
    binding_kind=""
    if command -v python3 >/dev/null 2>&1; then
      binding_kind="$(python3 - "${CODEX_DIR}/antigravity-codex-status.json" "$@" <<'PY_REMOTE_BINDING'
import json, os, sys
args = sys.argv[2:]
conv = os.environ.get('CODEX_CONV_ID', '')
for flag in ('--conv-id', '--run-id', '--sync-run-id'):
    if flag in args and args.index(flag) + 1 < len(args): conv = args[args.index(flag) + 1]
with open(sys.argv[1], encoding='utf-8-sig') as f: entry = json.load(f).get('runs', {}).get(conv, {})
print(entry.get('projectKind', '') if entry.get('status') != 'exited' else '')
PY_REMOTE_BINDING
)"
    elif grep -Eq '"projectKind"[[:space:]]*:[[:space:]]*"remote"' "${CODEX_DIR}/antigravity-codex-status.json"; then
      binding_kind="remote"
    fi
    if [[ "$binding_kind" == remote ]]; then echo "ERROR: Node.js is required for remote project execution." >&2; exit 127; fi
  fi
fi


usage() {
  cat <<'EOF' >&2
Usage:
  run-codex.sh doctor
  run-codex.sh list-options
  run-codex.sh sync-options [skill_md_path]
  run-codex.sh list-projects
  run-codex.sh init-shared      <workspace_dir> [--exclude-state]
  run-codex.sh list-sessions    <workspace_dir|--all|--unassigned> [--limit <N>] [--offset <N>]
  run-codex.sh show-session     <session_id> [--turns <N>]
  run-codex.sh cleanup-worktree <worktree_path> [--delete-branch] [--force]
  run-codex.sh execute <workspace_dir> [<plan_file> [output_last_message_file]] [--prompt <text>] [--output <file>] [--model <name>] [--effort <level>] [--tier <priority|default|flex|fast>] [--worktree] [--structured | --schema <file>] [--no-isolate] [--verbose]
  run-codex.sh review  <workspace_dir> [<spec_file> [output_last_message_file]] [--prompt <text>] [--output <file>] [--base <branch>] [--adversarial] [--model <name>] [--effort <level>] [--tier <priority|default|flex|fast>] [--structured | --schema <file>] [--no-isolate] [--verbose]
  run-codex.sh resume  <workspace_dir> [<fix_file>  [output_last_message_file]] [--prompt <text>] [--output <file>] [--session <id> | --last] [--model <name>] [--effort <level>] [--tier <priority|default|flex|fast>] [--quit-app-on-lock] [--no-queue-on-lock] [--no-isolate] [--verbose]
  run-codex.sh fork    <workspace_dir> [<plan_file> [output_last_message_file]] [--prompt <text>] [--output <file>] [--session <id>] [--model <name>] [--effort <level>] [--tier <priority|default|flex|fast>] [--no-isolate] [--verbose]

Environment variables (overridden by CLI flags):
  CODEX_MODEL       Override model name (defaults to top-level ~/.codex/config.toml)
  CODEX_EFFORT      Override model_reasoning_effort (e.g. low | medium | high | xhigh | max | ultra)
  CODEX_TIER        Override service_tier (priority | default | flex | fast)
  CODEX_ISOLATE=0   Disable --ignore-user-config whitelist isolation (load full desktop config.toml)
  CODEX_VERBOSE=1   Stream full codex process output to stdout instead of quiet log-summary mode.
  CODEX_QUIT_APP_ON_LOCK=1  Allow resume to gracefully close Codex Desktop App and retry once when hitting 'already has an active writer'.
  CODEX_QUEUE_ON_LOCK=0     Disable automatic 'codex queue --thread' fallback when hitting 'already has an active writer' (default: 1).
  CODEX_QUEUE_TIMEOUT_S     Seconds to wait for Codex Desktop to complete a queued turn (default: 600).
EOF
  exit 2
}

# Read ONLY top-level string keys (stops at the first [section] header so [profiles.*] never leaks)
read_toml_top_level() {
  local key="$1"
  local file="$2"
  if [[ ! -f "$file" ]]; then
    return 0
  fi
  awk -v k="$key" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    /^[[:space:]]*\[/ { exit }
    {
      line = $0
      sub(/^[[:space:]]+/, "", line)
      if (index(line, k) == 1) {
        rest = substr(line, length(k) + 1)
        if (rest ~ /^[[:space:]]*=/) {
          sub(/^[[:space:]]*=[[:space:]]*/, "", rest)
          if (substr(rest, 1, 1) == "\"") {
            rest = substr(rest, 2)
            sub(/".*/, "", rest)
            print rest
            exit
          } else if (substr(rest, 1, 1) == "\047") {
            rest = substr(rest, 2)
            sub(/\047.*/, "", rest)
            print rest
            exit
          }
        }
      }
    }
  ' "$file"
}

# Check a boolean key strictly inside the [features] TOML table
has_toml_feature_true() {
  local key="$1"
  local file="$2"
  if [[ ! -f "$file" ]]; then
    return 1
  fi
  awk -v k="$key" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    /^[[:space:]]*\[features\][[:space:]]*(#.*)?$/ { in_feat = 1; next }
    /^[[:space:]]*\[/ { in_feat = 0; next }
    in_feat {
      line = $0
      sub(/^[[:space:]]+/, "", line)
      if (index(line, k) == 1) {
        rest = substr(line, length(k) + 1)
        if (rest ~ /^[[:space:]]*=[[:space:]]*true([[:space:]]*(#.*)?)?$/) {
          found = 1
          exit
        }
      }
    }
    END { exit (found ? 0 : 1) }
  ' "$file"
}

# Extract session ID strictly from structured JSONL stdout (--json mode):
# Only inspects top-level JSON objects with type == "thread.started" and returns the FIRST match.
extract_session_id_from_jsonl() {
  local events_file="$1"
  if [[ ! -f "$events_file" ]] || [[ ! -s "$events_file" ]]; then
    return 0
  fi
  if command -v jq >/dev/null 2>&1; then
    jq -Rr 'fromjson? | select(type == "object" and .type == "thread.started" and (.thread_id | type == "string") and (.thread_id | length >= 8)) | .thread_id' "$events_file" 2>/dev/null | head -n 1 || true
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$events_file" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8", errors="replace") as f:
    for line in f:
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if isinstance(obj, dict) and obj.get("type") == "thread.started":
            tid = obj.get("thread_id")
            if isinstance(tid, str) and len(tid) >= 8:
                print(tid)
                break
PY
  elif command -v node >/dev/null 2>&1; then
    node -e '
const fs = require("fs");
for (const raw of fs.readFileSync(process.argv[1], "utf8").split(/\r?\n/)) {
  const line = raw.trim();
  if (!line.startsWith("{")) continue;
  try {
    const obj = JSON.parse(line);
    if (obj && typeof obj === "object" && obj.type === "thread.started" && typeof obj.thread_id === "string" && obj.thread_id.length >= 8) {
      console.log(obj.thread_id);
      process.exit(0);
    }
  } catch (_) {}
}
' "$events_file"
  else
    awk '
      /^[[:space:]]*\{.*"type"[[:space:]]*:[[:space:]]*"thread\.started"/ {
        if (match($0, /"thread_id"[[:space:]]*:[[:space:]]*"[0-9a-fA-F-]{8,}"/)) {
          val = substr($0, RSTART, RLENGTH)
          sub(/^"thread_id"[[:space:]]*:[[:space:]]*"/, "", val)
          sub(/"$/, "", val)
          print val
          exit
        }
      }
    ' "$events_file"
  fi
}

# Legacy fallback (ONLY when codex CLI does not support --json):
# Matches ONLY the FIRST standalone header line "^session id: <uuid>$" and stops immediately.
# Never searches for JSON events inside mixed text logs.
extract_session_id_from_text() {
  local log_file="$1"
  if [[ ! -f "$log_file" ]] || [[ ! -s "$log_file" ]]; then
    return 0
  fi
  awk '
    {
      low = tolower($0)
      if (low ~ /^[[:space:]]*session id:[[:space:]]*[0-9a-f-]{8,}[[:space:]]*$/) {
        val = $0
        sub(/^[[:space:]]*[Ss][Ee][Ss][Ss][Ii][Oo][Nn] [Ii][Dd]:[[:space:]]*/, "", val)
        sub(/[[:space:]]*$/, "", val)
        print val
        exit
      }
    }
  ' "$log_file"
}

# Extract aggregated token usage across turn.completed events in structured JSONL stdout
extract_usage_from_jsonl() {
  local events_file="$1"
  if [[ ! -f "$events_file" ]] || [[ ! -s "$events_file" ]]; then
    return 0
  fi
  if command -v jq >/dev/null 2>&1; then
    jq -Rs '
      split("\n")
      | map(try fromjson catch empty)
      | map(select(type == "object" and .type == "turn.completed" and (.usage | type == "object")))
      | if length == 0 then empty
        else
          {
            in: (map(.usage.input_tokens // 0) | add),
            cached: (map(.usage.cached_input_tokens // 0) | add),
            out: (map(.usage.output_tokens // 0) | add)
          }
          | "tokens: input=\(.in) (cached=\(.cached)) output=\(.out) total=\(.in + .out)"
        end
    ' "$events_file" 2>/dev/null | sed 's/^"//; s/"$//' || true
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$events_file" <<'PY' 2>/dev/null || true
import json, sys
inp = cached = out = turns = 0
with open(sys.argv[1], "r", encoding="utf-8", errors="replace") as f:
    for raw in f:
        line = raw.strip()
        if not line.startswith("{"):
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if isinstance(obj, dict) and obj.get("type") == "turn.completed":
            u = obj.get("usage")
            if isinstance(u, dict):
                turns += 1
                inp += int(u.get("input_tokens") or 0)
                cached += int(u.get("cached_input_tokens") or 0)
                out += int(u.get("output_tokens") or 0)
if turns > 0:
    print(f"tokens: input={inp} (cached={cached}) output={out} total={inp + out}")
PY
  elif command -v node >/dev/null 2>&1; then
    node -e '
const fs = require("fs");
let inp = 0, cached = 0, out = 0, turns = 0;
for (const raw of fs.readFileSync(process.argv[1], "utf8").split(/\r?\n/)) {
  const line = raw.trim();
  if (!line.startsWith("{")) continue;
  try {
    const obj = JSON.parse(line);
    if (obj && obj.type === "turn.completed" && obj.usage && typeof obj.usage === "object") {
      turns++;
      inp += Number(obj.usage.input_tokens || 0);
      cached += Number(obj.usage.cached_input_tokens || 0);
      out += Number(obj.usage.output_tokens || 0);
    }
  } catch (_) {}
}
if (turns > 0) console.log(`tokens: input=${inp} (cached=${cached}) output=${out} total=${inp + out}`);
' "$events_file" 2>/dev/null || true
  fi
}

emit_projects() {
  if command -v node >/dev/null 2>&1; then node "${SCRIPT_DIR}/remote-runner.mjs" --list-remote; fi
  local state_db="${CODEX_DIR}/state_5.sqlite"
  if [[ ! -f "$state_db" ]]; then
    return 0
  fi
  local out=""
  local py_bin
  for py_bin in "$(command -v python3 2>/dev/null || true)" "/usr/bin/python3"; do
    if [[ -n "$py_bin" ]] && [[ -x "$py_bin" ]]; then
      out="$("$py_bin" - "$state_db" <<'PY' 2>/dev/null || true
import os, sqlite3, sys
try:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
printed = 0
if {"projects", "project_roots"}.issubset(tables):
    p_cols = {r[1] for r in cur.execute("PRAGMA table_info(projects)").fetchall()}
    pr_cols = {r[1] for r in cur.execute("PRAGMA table_info(project_roots)").fetchall()}
    if {"id", "name"}.issubset(p_cols) and {"project_id", "path"}.issubset(pr_cols):
        order_clause = "ORDER BY p.position ASC" if "position" in p_cols else "ORDER BY p.name ASC"
        where_clause = "WHERE pr.position = (SELECT MIN(pr2.position) FROM project_roots pr2 WHERE pr2.project_id = p.id)" if "position" in pr_cols else ""
        cur.execute(f"""
        SELECT p.name, pr.path
        FROM projects p
        JOIN project_roots pr ON p.id = pr.project_id
        {where_clause}
        {order_clause}
        """)
        for name, path in cur.fetchall():
            if name and path:
                print(f"  - {name} | {path}")
                printed += 1
if printed == 0 and "threads" in tables:
    t_cols = {r[1] for r in cur.execute("PRAGMA table_info(threads)").fetchall()}
    if "cwd" in t_cols:
        ts_expr = "COALESCE(NULLIF(recency_at, 0), updated_at)" if "recency_at" in t_cols else ("updated_at" if "updated_at" in t_cols else "0")
        arch_clause = "WHERE archived = 0" if "archived" in t_cols else ""
        home_raw = os.path.expanduser("~").rstrip("\\/")
        try:
            home_real = os.path.realpath(home_raw).rstrip("\\/") if home_raw else ""
        except Exception:
            home_real = home_raw
        seen = set()
        for (cwd_v,) in cur.execute(f"SELECT COALESCE(cwd, '') FROM threads {arch_clause} ORDER BY {ts_expr} DESC").fetchall():
            n1 = (cwd_v or "").rstrip("\\/")
            if not n1 or n1 in ("/", home_raw, home_real):
                continue
            try:
                n2 = os.path.realpath(n1).rstrip("\\/")
            except Exception:
                n2 = n1
            if n2 in ("/", home_raw, home_real) or n1 in seen or n2 in seen:
                continue
            pname = os.path.basename(n1) or n1
            if not pname or pname.endswith(":"):
                continue
            seen.add(n1)
            seen.add(n2)
            print(f"  - {pname} | {n1}")
            printed += 1
            if printed >= 30:
                break
conn.close()
PY
)"
      if [[ -n "$out" ]]; then
        printf '%s\n' "$out"
        return 0
      fi
    fi
  done
  if command -v sqlite3 >/dev/null 2>&1; then
    sqlite3 -readonly "$state_db" \
      "SELECT '  - ' || p.name || ' | ' || pr.path FROM projects p JOIN project_roots pr ON p.id = pr.project_id WHERE pr.position = (SELECT MIN(pr2.position) FROM project_roots pr2 WHERE pr2.project_id = p.id) ORDER BY p.position ASC;" 2>/dev/null || true
  fi
}

emit_project_sessions() {
  local state_db="${CODEX_DIR}/state_5.sqlite"
  if [[ ! -f "$state_db" ]]; then
    return 0
  fi
  local out=""
  local py_bin
  for py_bin in "$(command -v python3 2>/dev/null || true)" "/usr/bin/python3"; do
    if [[ -n "$py_bin" ]] && [[ -x "$py_bin" ]]; then
      out="$("$py_bin" - "$state_db" <<'PY' 2>/dev/null || true
import datetime, os, sqlite3, sys
try:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
if "threads" not in tables:
    conn.close()
    sys.exit(0)
cols = {r[1] for r in cur.execute("PRAGMA table_info(threads)").fetchall()}
if not {"id", "cwd", "archived", "updated_at"}.issubset(cols):
    conn.close()
    sys.exit(0)
title_parts = [f"NULLIF({c}, '')" for c in ("name", "title", "preview") if c in cols]
title_expr = f"COALESCE({', '.join(title_parts)}, '')" if title_parts else "''"
ts_expr = "COALESCE(NULLIF(recency_at, 0), updated_at)" if "recency_at" in cols else "updated_at"
model_filter = "AND COALESCE(model, '') != 'codex-auto-review'" if "model" in cols else ""
lines = []
projs = []
proj_paths = set()
if {"projects", "project_roots"}.issubset(tables):
    p_cols = {r[1] for r in cur.execute("PRAGMA table_info(projects)").fetchall()}
    pr_cols = {r[1] for r in cur.execute("PRAGMA table_info(project_roots)").fetchall()}
    if {"id", "name"}.issubset(p_cols) and {"project_id", "path"}.issubset(pr_cols):
        p_order = "ORDER BY p.position ASC" if "position" in p_cols else "ORDER BY p.name ASC"
        pr_where = "WHERE pr.position = (SELECT MIN(pr2.position) FROM project_roots pr2 WHERE pr2.project_id = p.id)" if "position" in pr_cols else ""
        projs = cur.execute(f"""
        SELECT p.name, pr.path
        FROM projects p
        JOIN project_roots pr ON p.id = pr.project_id
        {pr_where}
        {p_order}
        """).fetchall()
        for r in cur.execute("SELECT path FROM project_roots").fetchall():
            if r and r[0]:
                proj_paths.add(r[0].rstrip("/"))
                proj_paths.add(os.path.realpath(r[0]).rstrip("/"))

all_active = cur.execute(
    f"""
    SELECT id, {ts_expr}, COALESCE(cwd, ''), {title_expr}
    FROM threads
    WHERE archived = 0
      {model_filter}
    ORDER BY {ts_expr} DESC
    """
).fetchall()
unassigned_rows = []
for sid, ts, cwd_val, title in all_active:
    raw_c = (cwd_val or "").rstrip("/")
    norm_c = os.path.realpath(cwd_val).rstrip("/") if cwd_val else ""
    if raw_c not in proj_paths and norm_c not in proj_paths:
        unassigned_rows.append((sid, ts, cwd_val, title))
if unassigned_rows:
    lines.append("  - __unassigned__:")
    for sid, ts, cwd_val, title in unassigned_rows[:15]:
        dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
        clean_title = " ".join(str(title).split())[:60]
        clean_cwd = " ".join(str(cwd_val).split())
        lines.append(f"    - {sid} | {dt} | {clean_cwd} | {clean_title}")
    if len(unassigned_rows) > 15:
        lines.append(f"    - __more__: {len(unassigned_rows) - 15}")
for pname, ppath in projs:
    if not pname or not ppath:
        continue
    norm = os.path.realpath(ppath).rstrip("/")
    total = cur.execute(
        f"""
        SELECT COUNT(*)
        FROM threads
        WHERE archived = 0
          {model_filter}
          AND (rtrim(cwd, '/') = ? OR rtrim(cwd, '/') = ?)
        """,
        (ppath.rstrip("/"), norm),
    ).fetchone()[0]
    rows = cur.execute(
        f"""
        SELECT id, {ts_expr}, {title_expr}
        FROM threads
        WHERE archived = 0
          {model_filter}
          AND (rtrim(cwd, '/') = ? OR rtrim(cwd, '/') = ?)
        ORDER BY {ts_expr} DESC
        LIMIT 15
        """,
        (ppath.rstrip("/"), norm),
    ).fetchall()
    if rows:
        lines.append(f"  - {pname}:")
        for sid, ts, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            clean_title = " ".join(str(title).split())[:60]
            lines.append(f"    - {sid} | {dt} | {clean_title}")
        if total > len(rows):
            lines.append(f"    - __more__: {total - len(rows)}")
conn.close()
if lines:
    print("\n".join(lines))
PY
)"
      if [[ -n "$out" ]]; then
        printf '%s\n' "$out"
        return 0
      fi
    fi
  done
}

emit_options() {
  local include_sessions="${1:-0}"
  local default_model default_effort default_tier
  default_model="$(read_toml_top_level "model" "$CONFIG_FILE")"
  default_effort="$(read_toml_top_level "model_reasoning_effort" "$CONFIG_FILE")"
  default_tier="$(read_toml_top_level "service_tier" "$CONFIG_FILE")"

  echo "- default_model: ${default_model:-default}"
  echo "- default_effort: ${default_effort:-default}"
  echo "- default_tier: ${default_tier:-default}"

  if [[ -f "$CACHE_FILE" ]]; then
    if command -v jq >/dev/null 2>&1; then
      echo "- models:"
      jq -r '.models[]? | select(.visibility == "list") | "  - \(.slug) (\(.display_name // .slug))"' "$CACHE_FILE"
      echo "- efforts: $(jq -r '[.models[]? | select(.visibility == "list") | .supported_reasoning_levels[]?.effort] | unique | join(", ")' "$CACHE_FILE")"
    elif command -v python3 >/dev/null 2>&1; then
      python3 - "$CACHE_FILE" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
models = [m for m in data.get("models", []) if m.get("visibility") == "list"]
print("- models:")
efforts = []
for m in models:
    slug = m.get("slug", "")
    name = m.get("display_name") or slug
    for x in m.get("supported_reasoning_levels", []):
        e = x.get("effort")
        if e and e not in efforts:
            efforts.append(e)
    print(f"  - {slug} ({name})")
print(f"- efforts: {', '.join(efforts)}")
PY
    elif command -v node >/dev/null 2>&1; then
      node -e '
const fs = require("fs");
const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const models = (data.models || []).filter(m => m.visibility === "list");
const efforts = [];
console.log("- models:");
for (const m of models) {
  for (const x of (m.supported_reasoning_levels || [])) {
    if (x.effort && !efforts.includes(x.effort)) efforts.push(x.effort);
  }
  console.log(`  - ${m.slug} (${m.display_name || m.slug})`);
}
console.log(`- efforts: ${efforts.join(", ")}`);
' "$CACHE_FILE"
    else
      echo "- models: (install jq, python3, or node to parse models_cache.json)"
      echo "- efforts: low, medium, high, xhigh"
    fi
  else
    echo "- models: (run codex once to populate ~/.codex/models_cache.json)"
    echo "- efforts: low, medium, high, xhigh"
  fi
  echo "- service_tiers: priority (快速/Fast), default (标准)"
  local proj_lines=""
  proj_lines="$(emit_projects || true)"
  if [[ -n "$proj_lines" ]]; then
    echo "- projects:"
    printf '%s\n' "$proj_lines"
  fi
  if [[ "$include_sessions" == "1" ]]; then
    local sess_lines=""
    sess_lines="$(emit_project_sessions || true)"
    if [[ -n "$sess_lines" ]]; then
      echo "- project_sessions:"
      printf '%s\n' "$sess_lines"
    fi
  fi
}

sync_options_into_skill() {
  local target_skill="${1:-$SKILL_MD_PATH}"
  local include_sessions="${2:-auto}"
  if [[ ! -f "$target_skill" ]]; then
    return 0
  fi
  if ! grep -q "CODEX_LIVE_OPTIONS_START" "$target_skill" || ! grep -q "CODEX_LIVE_OPTIONS_END" "$target_skill"; then
    return 0
  fi
  if [[ "$include_sessions" == "auto" ]]; then
    if [[ "$(basename "$target_skill")" == "SKILL.md" ]]; then
      include_sessions="1"
    else
      include_sessions="0"
    fi
  fi
  local opts_tmp
  opts_tmp="$(mktemp "${TMPDIR:-/tmp}/codex-opts.XXXXXX")"
  emit_options "$include_sessions" > "$opts_tmp"
  local out_tmp
  out_tmp="$(mktemp "${TMPDIR:-/tmp}/codex-skill.XXXXXX")"
  awk -v opts_file="$opts_tmp" '
    /<!-- CODEX_LIVE_OPTIONS_START -->/ {
      print
      while ((getline line < opts_file) > 0) print line
      close(opts_file)
      in_block = 1
      next
    }
    /<!-- CODEX_LIVE_OPTIONS_END -->/ {
      in_block = 0
      print
      next
    }
    !in_block { print }
  ' "$target_skill" > "$out_tmp"
  mv "$out_tmp" "$target_skill"
  rm -f "$opts_tmp"
}

file_size_mtime() {
  # Try GNU stat (-c) first: on BSD/macOS '-c' is an invalid option (0 stdout) and falls cleanly to BSD '-f'.
  # Never try '-f' first because GNU stat treats '-f' as --file-system and prints multi-line FS stats on the path arg!
  stat -L -c "%s:%Y" "$1" 2>/dev/null || stat -L -f "%z:%m" "$1" 2>/dev/null || echo "0:0"
}

compute_options_sync_sig() {
  local sig="" p s
  for p in "$CONFIG_FILE" "$CACHE_FILE" "${CODEX_DIR}/state_5.sqlite"; do
    if [[ -f "$p" ]]; then
      s="$(file_size_mtime "$p")"
    else
      s="missing"
    fi
    sig="${sig}|${s}"
  done
  printf '%s\n' "$sig"
}

sync_options_async_if_needed() {
  local stamp_file="${CODEX_DIR}/.agy-options-sync.stamp"
  local cur_sig
  cur_sig="$(compute_options_sync_sig)"
  if [[ -f "$stamp_file" ]] && [[ -f "$SKILL_MD_PATH" ]] && [[ -f "$RULES_MD_PATH" ]]; then
    local prev_sig=""
    IFS= read -r prev_sig < "$stamp_file" || true
    if [[ "$prev_sig" == "$cur_sig" ]]; then
      return 0
    fi
  fi
  (
    sync_options_into_skill "$SKILL_MD_PATH" 2>/dev/null || true
    sync_options_into_skill "$RULES_MD_PATH" 2>/dev/null || true
    mkdir -p "$CODEX_DIR" 2>/dev/null || true
    printf '%s\n' "$cur_sig" > "${stamp_file}.tmp.$$" 2>/dev/null && mv -f "${stamp_file}.tmp.$$" "$stamp_file" 2>/dev/null || rm -f "${stamp_file}.tmp.$$" 2>/dev/null
  ) </dev/null >/dev/null 2>&1 &
}

get_codex_exec_help() {
  local codex_bin
  codex_bin="$(command -v codex 2>/dev/null || true)"
  if [[ -z "$codex_bin" ]]; then
    return 0
  fi
  local stat_sig="" fsize=0
  stat_sig="$(file_size_mtime "$codex_bin")"
  fsize="${stat_sig%%:*}"
  # Cache native compiled binaries (>64KB) by path+size+mtime; run small wrapper/mock scripts directly
  if [[ "$fsize" =~ ^[0-9]+$ ]] && [[ "$fsize" -gt 65536 ]]; then
    local cache_key="${codex_bin}|${stat_sig}"
    local cache_file="${CODEX_DIR}/.agy-cli-help.cache"
    if [[ -f "$cache_file" ]]; then
      local first_line=""
      IFS= read -r first_line < "$cache_file" || true
      if [[ "$first_line" == "#KEY:${cache_key}" ]]; then
        tail -n +2 "$cache_file"
        return 0
      fi
    fi
    local help_out=""
    help_out="$(codex exec --help 2>&1 || true)"
    if [[ -n "$help_out" ]] && mkdir -p "$CODEX_DIR" 2>/dev/null; then
      local tmp_c="${cache_file}.tmp.$$"
      { printf '#KEY:%s\n' "$cache_key"; printf '%s\n' "$help_out"; } > "$tmp_c" 2>/dev/null && mv -f "$tmp_c" "$cache_file" 2>/dev/null || rm -f "$tmp_c" 2>/dev/null
    fi
    printf '%s\n' "$help_out"
    return 0
  fi
  codex exec --help 2>&1 || true
}

if [[ $# -lt 1 ]]; then
  usage
fi

MODE="$1"
shift

if [[ "$MODE" == "doctor" ]]; then
  FAILURES=0
  echo "=== antigravity-codex doctor ==="
  PLUGIN_JSON_PATH="$(cd "${SCRIPT_DIR}/../../.." 2>/dev/null && pwd)/plugin.json"
  PLUGIN_VER="unknown"
  if [[ -f "$PLUGIN_JSON_PATH" ]]; then
    PLUGIN_VER="$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$PLUGIN_JSON_PATH" | head -n 1)"
  fi
  echo "  [OK]   plugin: antigravity-codex v${PLUGIN_VER:-unknown} ($(uname -s 2>/dev/null || echo unknown)/$(uname -m 2>/dev/null || echo unknown))"
  if command -v codex >/dev/null 2>&1; then
    CODEX_BIN_PATH="$(command -v codex)"
    CODEX_VER="$(codex --version 2>&1 | head -n 1 || true)"
    echo "  [OK]   codex CLI: ${CODEX_VER:-found} (${CODEX_BIN_PATH})"
    if codex login status >/dev/null 2>&1; then
      LOGIN_MSG="$(codex login status 2>&1 | head -n 1 || true)"
      echo "  [OK]   codex auth: ${LOGIN_MSG:-authenticated}"
    else
      echo "  [FAIL] codex auth: not signed in (run 'codex login' in terminal)"
      FAILURES=$((FAILURES + 1))
    fi
    DOC_HELP="$(codex exec --help 2>&1 || true)"
    CAPS=()
    echo "$DOC_HELP" | grep -q -- '--json' && CAPS+=("--json")
    echo "$DOC_HELP" | grep -q -- '--output-schema' && CAPS+=("--output-schema")
    echo "$DOC_HELP" | grep -q -- '--worktree' && CAPS+=("--worktree")
    echo "$DOC_HELP" | grep -q -- '--ignore-user-config' && CAPS+=("--ignore-user-config")
    echo "$DOC_HELP" | grep -q -- '--approve-for-me' && CAPS+=("--approve-for-me")
    echo "  [OK]   codex exec flags: ${CAPS[*]:-basic}"
    DOC_QUEUE_HELP="$(codex queue --help </dev/null 2>&1 || true)"
    if printf '%s' "$DOC_QUEUE_HELP" | grep -q -- '--thread' && printf '%s' "$DOC_QUEUE_HELP" | grep -q -- '--message'; then
      echo "  [OK]   codex queue: available (auto-queues locked Desktop threads)"
    else
      echo "  [INFO] codex queue: not available in this CLI version"
    fi
  else
    echo "  [FAIL] codex CLI: not found in PATH"
    FAILURES=$((FAILURES + 1))
  fi

  if [[ -f "$CONFIG_FILE" ]]; then
    DM="$(read_toml_top_level "model" "$CONFIG_FILE")"
    DE="$(read_toml_top_level "model_reasoning_effort" "$CONFIG_FILE")"
    DT="$(read_toml_top_level "service_tier" "$CONFIG_FILE")"
    DP="$(read_toml_top_level "model_provider" "$CONFIG_FILE")"
    echo "  [OK]   config.toml: model=${DM:-default} effort=${DE:-default} tier=${DT:-default} provider=${DP:-openai}"
  else
    echo "  [WARN] config.toml: not found at ${CONFIG_FILE}"
  fi

  if [[ -f "$CACHE_FILE" ]]; then
    echo "  [OK]   models_cache.json: found (${CACHE_FILE})"
  else
    echo "  [WARN] models_cache.json: not found (run codex once to populate)"
  fi

  if [[ -f "${CODEX_DIR}/state_5.sqlite" ]]; then
    DOC_PY="$(for c in "$(command -v python3 2>/dev/null || true)" "/usr/bin/python3"; do if [[ -n "$c" && -x "$c" ]] && "$c" -c "import sqlite3" >/dev/null 2>&1; then printf '%s' "$c"; break; fi; done)"
    if [[ -n "$DOC_PY" ]]; then
      SCHEMA_CHECK="$("$DOC_PY" - "${CODEX_DIR}/state_5.sqlite" <<'PY' 2>/dev/null || echo "CORRUPT"
import sqlite3, sys
try:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
missing = sorted({"projects", "project_roots", "threads"} - tables)
if missing:
    print("INCOMPATIBLE:missing tables " + ",".join(missing))
else:
    req = {
        "projects": {"id", "name"},
        "project_roots": {"project_id", "path"},
        "threads": {"id", "cwd", "archived", "updated_at"},
    }
    bad = []
    for tbl, need in req.items():
        cols = {r[1] for r in cur.execute(f"PRAGMA table_info({tbl})").fetchall()}
        miss_c = sorted(need - cols)
        if miss_c:
            bad.append(f"{tbl}({','.join(miss_c)})")
    if bad:
        print("INCOMPATIBLE:missing columns " + "; ".join(bad))
    else:
        print("OK")
conn.close()
PY
)"
      if [[ "$SCHEMA_CHECK" == "OK" ]]; then
        PROJ_COUNT="$(emit_projects | wc -l | tr -d '[:space:]')"
        echo "  [OK]   state_5.sqlite: schema compatible (${PROJ_COUNT:-0} Codex projects)"
      elif [[ "$SCHEMA_CHECK" == INCOMPATIBLE:* ]]; then
        echo "  [WARN] state_5.sqlite: schema incompatible (${SCHEMA_CHECK#INCOMPATIBLE:}) — degraded to current workspace mode"
      else
        echo "  [WARN] state_5.sqlite: unreadable or corrupted — degraded to current workspace mode"
      fi
    elif command -v sqlite3 >/dev/null 2>&1; then
      PROJ_COUNT="$(emit_projects | wc -l | tr -d '[:space:]')"
      echo "  [OK]   state_5.sqlite: found via sqlite3 (${PROJ_COUNT:-0} Codex projects)"
    else
      echo "  [WARN] state_5.sqlite: found, but python3/sqlite3 unavailable (project/session lookup degraded; core execute/review still works)"
    fi
  else
    echo "  [WARN] state_5.sqlite: not found (Codex Desktop project/session lookup unavailable)"
  fi

  if command -v git >/dev/null 2>&1; then
    GIT_VER="$(git --version 2>&1 | head -n 1 || true)"
    echo "  [OK]   git: ${GIT_VER}"
  else
    echo "  [WARN] git: not found (--worktree and git diff summaries unavailable)"
  fi

  HELPERS=()
  command -v python3 >/dev/null 2>&1 && HELPERS+=("python3")
  command -v jq >/dev/null 2>&1 && HELPERS+=("jq")
  command -v node >/dev/null 2>&1 && HELPERS+=("node")
  command -v sqlite3 >/dev/null 2>&1 && HELPERS+=("sqlite3")
  echo "  [OK]   helpers: ${HELPERS[*]:-none (fallback awk only)}"

  if [[ -f "$SKILL_MD_PATH" ]]; then
    if grep -q '<USER_HOME>' "$SKILL_MD_PATH"; then
      echo "  [WARN] SKILL.md: still contains <USER_HOME> placeholder (run install.sh)"
    elif grep -Fxq -- '- (not synced yet)' "$SKILL_MD_PATH"; then
      echo "  [WARN] SKILL.md: live options not synced yet (run sync-options)"
    else
      echo "  [OK]   SKILL.md: installed and live options synced (${SKILL_MD_PATH})"
    fi
  else
    echo "  [WARN] SKILL.md: not found at ${SKILL_MD_PATH}"
  fi

  if [[ "$FAILURES" -gt 0 ]]; then
    echo "==> Doctor finished with ${FAILURES} failure(s)."
    exit 1
  fi
  echo "==> Doctor passed: environment is ready."
  exit 0
fi

if [[ "$MODE" == "cleanup-worktree" ]]; then
  [[ $# -ge 1 ]] || usage
  WT_PATH="$1"
  shift
  DELETE_BRANCH="0"
  FORCE_CLEANUP="0"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --delete-branch) DELETE_BRANCH="1"; shift ;;
      --force) FORCE_CLEANUP="1"; shift ;;
      *) echo "ERROR: Unknown option '$1' for cleanup-worktree" >&2; usage ;;
    esac
  done
  if ! command -v git >/dev/null 2>&1; then
    echo "ERROR: 'git' is required for cleanup-worktree." >&2
    exit 127
  fi
  if [[ ! -d "$WT_PATH" ]]; then
    echo "ERROR: Worktree directory does not exist: $WT_PATH" >&2
    exit 2
  fi
  WT_REAL="$(cd "$WT_PATH" && pwd -P)"
  if [[ -d "${WT_REAL}/.git" ]]; then
    echo "ERROR: Refusing to remove main Git repository checkout: $WT_REAL" >&2
    exit 2
  fi
  if [[ ! -f "${WT_REAL}/.git" ]]; then
    echo "ERROR: Directory is not a linked Git worktree: $WT_REAL" >&2
    exit 2
  fi
  COMMON_GIT_DIR="$(git -C "$WT_REAL" rev-parse --git-common-dir 2>/dev/null || true)"
  if [[ -z "$COMMON_GIT_DIR" ]]; then
    echo "ERROR: Unable to resolve parent Git repository for worktree: $WT_REAL" >&2
    exit 2
  fi
  if [[ "$COMMON_GIT_DIR" != /* ]]; then
    COMMON_GIT_DIR="$(cd "${WT_REAL}/${COMMON_GIT_DIR}" && pwd -P)"
  else
    COMMON_GIT_DIR="$(cd "$COMMON_GIT_DIR" && pwd -P)"
  fi
  MAIN_REPO="$(dirname "$COMMON_GIT_DIR")"
  WT_BRANCH="$(git -C "$WT_REAL" symbolic-ref --short HEAD 2>/dev/null || true)"
  WT_HEAD="$(git -C "$WT_REAL" rev-parse --verify HEAD 2>/dev/null || true)"

  if [[ "$FORCE_CLEANUP" != "1" ]]; then
    DIRTY_STATUS="$(git -C "$WT_REAL" status --porcelain 2>/dev/null || true)"
    if [[ -n "$DIRTY_STATUS" ]]; then
      echo "ERROR: Worktree has uncommitted changes. Commit/stash them first or pass --force: $WT_REAL" >&2
      exit 2
    fi

    if [[ -n "$WT_HEAD" ]]; then
      if [[ -z "$WT_BRANCH" ]]; then
        REACHABLE_REFS="$(git -C "$MAIN_REPO" for-each-ref --contains "$WT_HEAD" --format='%(refname)' refs/heads refs/tags 2>/dev/null || true)"
        if [[ -z "$REACHABLE_REFS" ]]; then
          SHORT_HEAD="$(git -C "$WT_REAL" rev-parse --short HEAD 2>/dev/null || printf '%s' "$WT_HEAD")"
          echo "ERROR: Detached worktree HEAD (${SHORT_HEAD}) has commits not reachable from any branch or tag. Create a branch to preserve them or pass --force: $WT_REAL" >&2
          exit 2
        fi
      elif [[ "$DELETE_BRANCH" == "1" ]]; then
        OTHER_REFS="$(git -C "$MAIN_REPO" for-each-ref --contains "$WT_HEAD" --format='%(refname)' refs/heads refs/tags 2>/dev/null | grep -v "^refs/heads/${WT_BRANCH}$" || true)"
        if [[ -z "$OTHER_REFS" ]]; then
          echo "ERROR: Branch '${WT_BRANCH}' has commits not reachable from any other branch or tag. Merge it first or pass --force: $WT_REAL" >&2
          exit 2
        fi
      fi
    fi
  fi

  if [[ "$FORCE_CLEANUP" == "1" ]]; then
    git -C "$MAIN_REPO" worktree remove --force "$WT_REAL"
  else
    git -C "$MAIN_REPO" worktree remove "$WT_REAL"
  fi
  echo "==> [Codex Engineer] Removed worktree: $WT_REAL"

  if [[ "$DELETE_BRANCH" == "1" ]] && [[ -n "$WT_BRANCH" ]]; then
    if [[ "$FORCE_CLEANUP" == "1" ]]; then
      git -C "$MAIN_REPO" branch -D "$WT_BRANCH"
    else
      git -C "$MAIN_REPO" branch -d "$WT_BRANCH"
    fi
    echo "==> [Codex Engineer] Deleted branch: $WT_BRANCH"
  fi
  exit 0
fi

find_python() {
  local cand
  for cand in "$(command -v python3 2>/dev/null || true)" "/usr/bin/python3"; do
    if [[ -n "$cand" ]] && [[ -x "$cand" ]] && "$cand" -c "import json" >/dev/null 2>&1; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

if [[ "$MODE" == "set-status" ]]; then
  ST_VAL="ready"
  ST_WS=""
  ST_PROJ=""
  ST_SID=""
  ST_TITLE=""
  ST_M=""
  ST_E=""
  ST_T=""
  ST_RUN_ID=""
  ST_FORCE="0"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --status) ST_VAL="${2:-ready}"; shift 2 ;;
      --workspace) ST_WS="${2:-}"; shift 2 ;;
      --project) ST_PROJ="${2:-}"; shift 2 ;;
      --session) ST_SID="${2:-}"; shift 2 ;;
      --session-title) ST_TITLE="${2:-}"; shift 2 ;;
      --run-id) ST_RUN_ID="${2:-}"; shift 2 ;;
      --model) ST_M="${2:-}"; shift 2 ;;
      --effort) ST_E="${2:-}"; shift 2 ;;
      --tier) ST_T="${2:-}"; shift 2 ;;
      --force) ST_FORCE="1"; shift ;;
      *) shift ;;
    esac
  done
  STATUS_PATH="${CODEX_DIR}/antigravity-codex-status.json"
  if [[ -z "$ST_PROJ" ]] && [[ -n "$ST_WS" ]]; then
    ST_PROJ="$(basename "$ST_WS")"
  fi
  PY_BIN="$(find_python 2>/dev/null || true)"
  if [[ -n "$PY_BIN" ]]; then
    mkdir -p "$CODEX_DIR" 2>/dev/null || true
    set +e
    STATUS_PATH="$STATUS_PATH" ST_VAL="$ST_VAL" ST_WS="$ST_WS" ST_PROJ="$ST_PROJ" \
    ST_SID="$ST_SID" ST_TITLE="$ST_TITLE" ST_RUN_ID="$ST_RUN_ID" ST_M="$ST_M" ST_E="$ST_E" ST_T="$ST_T" ST_FORCE="$ST_FORCE" \
    "$PY_BIN" - <<'PY'
import json, os, sys, time
try:
    import fcntl
except Exception:
    fcntl = None

p = os.environ["STATUS_PATH"]
wlock_p = p + ".write.lock"
wlock_fd = None
try:
    os.makedirs(os.path.dirname(p), exist_ok=True)
    try:
        _lock_timeout = max(0.05, float(os.environ.get("CODEX_STATUS_LOCK_TIMEOUT_S", "3.0")))
    except Exception:
        _lock_timeout = 3.0
    _dl = time.monotonic() + _lock_timeout
    while time.monotonic() < _dl:
        try:
            wlock_fd = os.open(wlock_p, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            os.write(wlock_fd, f"{os.getpid()}\n".encode("ascii"))
            break
        except FileExistsError:
            try:
                if time.time() - os.path.getmtime(wlock_p) > 15.0:
                    os.unlink(wlock_p)
                    continue
            except OSError:
                pass
            time.sleep(0.02)
except Exception as e:
    sys.stderr.write(f"ERROR: Failed to open status lock file: {e}\n")
    sys.exit(1)

if wlock_fd is None:
    sys.stderr.write(f"ERROR: Timed out acquiring status lock: {wlock_p}\n")
    sys.exit(1)

try:
    now = int(time.time())
    store = {}
    if os.path.isfile(p):
        try:
            with open(p, "r", encoding="utf-8") as f:
                raw = json.load(f) or {}
            if isinstance(raw, dict):
                if raw.get("schema_version") == 2 and isinstance(raw.get("runs"), dict):
                    store = raw
                elif raw.get("workspace"):
                    k0 = os.path.realpath(raw["workspace"]).rstrip("/") or raw["workspace"]
                    store = {"schema_version": 2, "active_key": k0, "updated_at": now, "runs": {k0: raw}}
        except Exception:
            store = {}
    runs = store.get("runs") if isinstance(store.get("runs"), dict) else {}
    raw_ws = os.environ.get("ST_WS", "")
    ws_key = (os.path.realpath(raw_ws).rstrip("/") or raw_ws) if raw_ws else ""
    st_val = os.environ["ST_VAL"]
    st_sid = os.environ.get("ST_SID", "")
    st_run_id = os.environ.get("ST_RUN_ID", "")
    st_force = os.environ.get("ST_FORCE", "0") == "1"
    mutated = False
    found_running = False

    def resolve_entry_pid(rk, rv):
        try:
            rp = int(rv.get("runner_pid") or 0)
            if rp > 1:
                return rp
        except Exception:
            pass
        if isinstance(rk, str) and rk.startswith("run-"):
            parts = rk.rsplit("-", 1)
            if len(parts) == 2 and parts[1].isdigit():
                rp = int(parts[1])
                if rp > 1:
                    return rp
        return 0

    def is_actively_running(rk, rv):
        if not isinstance(rv, dict) or rv.get("status") not in ("running", "stopping"):
            return False
        if st_force:
            rv["status"] = "cancelled"
            rv["runner_pid"] = None
            rv["finished_at"] = now
            rv["updated_at"] = now
            return False
        pid = resolve_entry_pid(rk, rv)
        if pid > 1 and pid != os.getpid():
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                rv["status"] = "cancelled"
                rv["runner_pid"] = None
                rv["finished_at"] = now
                rv["updated_at"] = now
                return False
            except PermissionError:
                return True
            except OSError:
                return True
        return True

    def has_running_child(target_key, target_entry):
        t_ws = (target_entry.get("ws_key") or (os.path.realpath(target_entry["workspace"]).rstrip("/") if target_entry.get("workspace") else "")) if isinstance(target_entry, dict) else ""
        t_sid = (target_entry.get("session_id") or "").strip() if isinstance(target_entry, dict) else ""
        for rk, rv in runs.items():
            if rk == target_key or not isinstance(rv, dict) or rv.get("status") not in ("running", "stopping"):
                continue
            r_conv = (rv.get("conv_id") or "").strip()
            matched = False
            if r_conv and r_conv == target_key:
                matched = True
            elif not r_conv and t_sid and (rv.get("session_id") or "").strip() == t_sid:
                r_ws = rv.get("ws_key") or (os.path.realpath(rv["workspace"]).rstrip("/") if rv.get("workspace") else "")
                if not t_ws or not r_ws or r_ws == t_ws:
                    matched = True
            if matched and is_actively_running(rk, rv):
                return True
        return False

    if st_val == "exited":
        if st_run_id:
            v = runs.get(st_run_id)
            if isinstance(v, dict):
                if is_actively_running(st_run_id, v) or has_running_child(st_run_id, v):
                    found_running = True
                else:
                    v["status"] = "exited"
                    v["updated_at"] = now
                    v["finished_at"] = now
                    mutated = True
            else:
                orphans = [(ck, cv) for ck, cv in runs.items() if isinstance(cv, dict) and cv.get("conv_id") == st_run_id]
                if orphans:
                    if any(is_actively_running(ck, cv) for ck, cv in orphans):
                        found_running = True
                    else:
                        runs[st_run_id] = {
                            "run_id": st_run_id,
                            "status": "exited",
                            "workspace": orphans[0][1].get("workspace", ""),
                            "ws_key": orphans[0][1].get("ws_key", ""),
                            "updated_at": now,
                            "finished_at": now,
                        }
                        mutated = True
        elif st_sid:
            for k, v in list(runs.items()):
                if not isinstance(v, dict):
                    continue
                v_ws = v.get("ws_key") or (os.path.realpath(v["workspace"]).rstrip("/") if v.get("workspace") else "")
                if ws_key and v_ws != ws_key:
                    continue
                if v.get("session_id") == st_sid:
                    if is_actively_running(k, v) or has_running_child(k, v):
                        found_running = True
                    else:
                        v["status"] = "exited"
                        v["updated_at"] = now
                        v["finished_at"] = now
                        mutated = True
        elif ws_key:
            for k, v in list(runs.items()):
                if not isinstance(v, dict):
                    continue
                v_ws = v.get("ws_key") or (os.path.realpath(v["workspace"]).rstrip("/") if v.get("workspace") else "")
                if v_ws == ws_key:
                    if is_actively_running(k, v) or has_running_child(k, v):
                        found_running = True
                    else:
                        v["status"] = "exited"
                        v["updated_at"] = now
                        v["finished_at"] = now
                        mutated = True
        else:
            target_key = store.get("active_key", "")
            if target_key and target_key in runs and isinstance(runs[target_key], dict):
                if is_actively_running(target_key, runs[target_key]) or has_running_child(target_key, runs[target_key]):
                    found_running = True
                else:
                    runs[target_key]["status"] = "exited"
                    runs[target_key]["updated_at"] = now
                    runs[target_key]["finished_at"] = now
                    mutated = True

        if not mutated:
            label = st_run_id or st_sid or ws_key
            if found_running:
                sys.stderr.write(f"ERROR: Target task is still running and cannot be exited: {label}\n")
                sys.exit(4)
            sys.stderr.write(f"ERROR: Target binding not found: {label}\n")
            sys.exit(3)

        running_keys = [k for k, v in runs.items() if isinstance(v, dict) and v.get("status") == "running"]
        if running_keys:
            running_keys.sort(key=lambda k: runs[k].get("updated_at") or 0, reverse=True)
            active_key = running_keys[0]
        else:
            active_key = store.get("active_key", "")
    else:
        if st_run_id:
            key = st_run_id
        elif ws_key and st_sid:
            key = f"lock-{ws_key}::{st_sid}"
        elif ws_key:
            key = f"lock-{ws_key}"
        else:
            key = "__default__"
        runs[key] = {
            "run_id": key,
            "binding_id": f"bind-{int(time.time() * 1000)}-{os.getpid()}",
            "ws_key": ws_key,
            "status": st_val,
            "mode": "locked",
            "workspace": raw_ws,
            "project_name": os.environ.get("ST_PROJ", ""),
            "session_id": st_sid,
            "session_title": os.environ.get("ST_TITLE", ""),
            "model": os.environ.get("ST_M", ""),
            "effort": os.environ.get("ST_E", ""),
            "tier": os.environ.get("ST_T", ""),
            "started_at": None,
            "finished_at": now,
            "duration_s": None,
            "exit_code": None,
            "usage": "",
            "git_status": "",
            "git_diff_stat": "",
            "summary_preview": "",
            "events_file": "",
            "updated_at": now,
        }
        running_keys = [k for k, v in runs.items() if isinstance(v, dict) and v.get("status") == "running"]
        active_key = running_keys[0] if running_keys else key

    if len(runs) > 16:
        keep = sorted(runs.keys(), key=lambda k: (1 if runs[k].get("status") == "running" else 0, runs[k].get("updated_at") or 0), reverse=True)[:16]
        runs = {k: runs[k] for k in keep}

    out = {"schema_version": 2, "active_key": active_key, "updated_at": now, "runs": runs}
    tmp = p + ".tmp." + str(os.getpid())
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=2)
        os.replace(tmp, p)
    except Exception as e:
        sys.stderr.write(f"ERROR: Failed to persist status file: {e}\n")
        sys.exit(1)
finally:
    if wlock_fd is not None:
        try:
            os.close(wlock_fd)
        except Exception:
            pass
        try:
            os.unlink(wlock_p)
        except Exception:
            pass
PY
    SET_ST_RC=$?
    set -e
    exit "$SET_ST_RC"
  fi
  echo "ERROR: Python is required to update console status safely without losing state." >&2
  exit 1
fi

if [[ "$MODE" == "list-options" ]]; then
  emit_options
  exit 0
fi

if [[ "$MODE" == "sync-options" ]]; then
  if [[ $# -ge 1 ]]; then
    sync_options_into_skill "$1"
  else
    sync_options_into_skill "$SKILL_MD_PATH"
    sync_options_into_skill "$RULES_MD_PATH"
  fi
  exit 0
fi

if [[ "$MODE" == "list-projects" ]]; then
  proj_lines="$(emit_projects || true)"
  if [[ -n "$proj_lines" ]]; then
    printf '%s\n' "$proj_lines"
  else
    echo "No Codex projects found in ${CODEX_DIR}/state_5.sqlite"
  fi
  exit 0
fi

if [[ "$MODE" == "init-shared" ]]; then
  [[ $# -ge 1 ]] || usage
  TARGET_WS="$1"
  shift
  EXCLUDE_STATE="0"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --exclude-state) EXCLUDE_STATE="1"; shift ;;
      *) echo "ERROR: Unknown option '$1' for init-shared" >&2; usage ;;
    esac
  done
  if [[ ! -d "$TARGET_WS" ]]; then
    echo "ERROR: Workspace directory does not exist: $TARGET_WS" >&2
    exit 2
  fi
  TARGET_WS="$(cd "$TARGET_WS" && pwd)"
  mkdir -p "${TARGET_WS}/.agents/skills" "${TARGET_WS}/.agents/hooks"

  if [[ ! -f "${TARGET_WS}/AGENTS.md" ]]; then
    cat > "${TARGET_WS}/AGENTS.md" <<'EOF'
# Project Agent Conventions (Shared by Codex & Antigravity)

- **Hot State Handoff**: Read `.agents/state.md` at the start of a session to see recent work from other agents, and update it concisely (< 50 lines) after meaningful code changes.
- **Long-Term Memory**: If a shared Memory MCP (such as `basic-memory`) is available, record lasting architecture decisions, environment caveats, and design trade-offs there.
- **Shared Project Skills**: Place project-specific skills under `.agents/skills/<name>/SKILL.md` so both Codex and Antigravity discover them natively.
EOF
    echo "  [CREATED] ${TARGET_WS}/AGENTS.md"
  else
    echo "  [KEPT]    ${TARGET_WS}/AGENTS.md (already exists)"
  fi

  if [[ ! -f "${TARGET_WS}/.agents/state.md" ]]; then
    cat > "${TARGET_WS}/.agents/state.md" <<'EOF'
# Shared Workspace State

- **Current Goal**: (describe active milestone or task)
- **Last Updated By**: (Codex / Antigravity / /codex)
- **Recent Changes**:
  - None recorded yet.
- **Known Issues / Guardrails**:
  - None recorded yet.
- **Next Steps**:
  - None recorded yet.
EOF
    echo "  [CREATED] ${TARGET_WS}/.agents/state.md"
  else
    echo "  [KEPT]    ${TARGET_WS}/.agents/state.md (already exists)"
  fi

  HOOK_SH="${TARGET_WS}/.agents/hooks/session-context.sh"
  if [[ ! -f "$HOOK_SH" ]]; then
    cat > "$HOOK_SH" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
echo "=== Shared Workspace Context ==="
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "-- git status --short --"
  git status --short || true
  echo "-- recent commits --"
  git log -n 5 --oneline 2>/dev/null || true
fi
if [[ -f "${ROOT}/.agents/state.md" ]]; then
  echo "-- .agents/state.md --"
  head -n 60 "${ROOT}/.agents/state.md"
fi
EOF
    chmod +x "$HOOK_SH"
    echo "  [CREATED] ${HOOK_SH}"
  else
    echo "  [KEPT]    ${HOOK_SH} (already exists)"
  fi

  HOOKS_JSON="${TARGET_WS}/.agents/hooks.json"
  if [[ ! -f "$HOOKS_JSON" ]]; then
    cat > "$HOOKS_JSON" <<'EOF'
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash .agents/hooks/session-context.sh"
          }
        ]
      }
    ]
  }
}
EOF
    echo "  [CREATED] ${HOOKS_JSON}"
  else
    echo "  [KEPT]    ${HOOKS_JSON} (already exists)"
  fi

  if [[ "$EXCLUDE_STATE" == "1" ]]; then
    if git -C "$TARGET_WS" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      EXCLUDE_FILE="$(git -C "$TARGET_WS" rev-parse --git-path info/exclude)"
      if [[ "$EXCLUDE_FILE" != /* ]]; then
        EXCLUDE_FILE="${TARGET_WS}/${EXCLUDE_FILE}"
      fi
      mkdir -p "$(dirname "$EXCLUDE_FILE")"
      touch "$EXCLUDE_FILE"
      if ! grep -Fxq ".agents/state.md" "$EXCLUDE_FILE"; then
        printf '\n.agents/state.md\n' >> "$EXCLUDE_FILE"
        echo "  [UPDATED] Added .agents/state.md to ${EXCLUDE_FILE}"
      else
        echo "  [KEPT]    .agents/state.md already in ${EXCLUDE_FILE}"
      fi
    else
      echo "  [WARN]    --exclude-state skipped: not a Git repository." >&2
    fi
  fi
  echo "==> Shared workspace initialized: ${TARGET_WS}"
  exit 0
fi

if [[ "$MODE" == "list-sessions" ]]; then
  [[ $# -ge 1 ]] || usage
  ALL_SESSIONS="0"
  UNASSIGNED_ONLY="0"
  TARGET_WS=""
  if [[ "$1" == "--all" ]]; then
    ALL_SESSIONS="1"
    shift
  elif [[ "$1" == "--unassigned" ]]; then
    UNASSIGNED_ONLY="1"
    shift
  else
    TARGET_WS="$1"
    shift
  fi
  LIMIT="10"
  OFFSET="0"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --all)
        ALL_SESSIONS="1"
        shift
        ;;
      --unassigned)
        UNASSIGNED_ONLY="1"
        shift
        ;;
      --limit)
        [[ $# -ge 2 ]] || { echo "ERROR: --limit requires a positive integer" >&2; exit 2; }
        LIMIT="$2"
        shift 2
        ;;
      --offset)
        [[ $# -ge 2 ]] || { echo "ERROR: --offset requires a non-negative integer" >&2; exit 2; }
        OFFSET="$2"
        shift 2
        ;;
      *) echo "ERROR: Unknown option '$1' for list-sessions" >&2; usage ;;
    esac
  done
  if ! [[ "$LIMIT" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: --limit must be a positive integer, got '$LIMIT'" >&2
    exit 2
  fi
  if ! [[ "$OFFSET" =~ ^[0-9]+$ ]]; then
    echo "ERROR: --offset must be a non-negative integer, got '$OFFSET'" >&2
    exit 2
  fi
  if [[ "$ALL_SESSIONS" != "1" ]] && [[ "$UNASSIGNED_ONLY" != "1" ]]; then
    if [[ ! -d "$TARGET_WS" ]]; then
      echo "ERROR: Workspace directory does not exist: $TARGET_WS" >&2
      exit 2
    fi
    TARGET_WS="$(cd "$TARGET_WS" && pwd -P)"
  fi
  STATE_DB="${CODEX_DIR}/state_5.sqlite"
  if [[ ! -f "$STATE_DB" ]]; then
    echo "No Codex session database found at: $STATE_DB"
    exit 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    LIST_MODE="ws"
    if [[ "$UNASSIGNED_ONLY" == "1" ]]; then
      LIST_MODE="unassigned"
    elif [[ "$ALL_SESSIONS" == "1" ]]; then
      LIST_MODE="all"
    fi
    python3 - "$STATE_DB" "$TARGET_WS" "$LIMIT" "$OFFSET" "$LIST_MODE" <<'PY'
import datetime, os, sqlite3, sys
db_path, raw_target, limit, offset, list_mode = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
cwd_target = "" if list_mode != "ws" else os.path.realpath(raw_target)
try:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro&immutable=1", uri=True)
cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
if "threads" not in tables:
    conn.close()
    print("WARN: state_5.sqlite schema incompatible (missing table: threads); degraded to current workspace mode")
    sys.exit(0)
cols = {row[1] for row in cur.execute("PRAGMA table_info(threads)").fetchall()}
miss_cols = sorted({"id", "cwd", "archived", "updated_at"} - cols)
if miss_cols:
    conn.close()
    print(f"WARN: state_5.sqlite schema incompatible (missing threads columns: {','.join(miss_cols)}); degraded to current workspace mode")
    sys.exit(0)
title_parts = [f"NULLIF({c}, '')" for c in ("name", "title", "preview") if c in cols]
title_expr = f"COALESCE({', '.join(title_parts)}, '')" if title_parts else "''"
model_expr = "COALESCE(model, '')" if "model" in cols else "''"
model_filter = "AND COALESCE(model, '') != 'codex-auto-review'" if "model" in cols else ""
ts_expr = "COALESCE(NULLIF(recency_at, 0), updated_at)" if "recency_at" in cols else "updated_at"
if list_mode == "unassigned":
    proj_paths = set()
    if "project_roots" in tables:
        for r in cur.execute("SELECT path FROM project_roots").fetchall():
            if r and r[0]:
                proj_paths.add(r[0].rstrip("/"))
                proj_paths.add(os.path.realpath(r[0]).rstrip("/"))
    all_rows = cur.execute(
        f"""
        SELECT id, {ts_expr}, {model_expr}, COALESCE(cwd, ''), {title_expr}
        FROM threads
        WHERE archived = 0
          {model_filter}
        ORDER BY {ts_expr} DESC
        """
    ).fetchall()
    filtered = []
    for sid, ts, model, cwd_val, title in all_rows:
        raw_c = (cwd_val or "").rstrip("/")
        norm_c = os.path.realpath(cwd_val).rstrip("/") if cwd_val else ""
        if raw_c not in proj_paths and norm_c not in proj_paths:
            filtered.append((sid, ts, model, cwd_val, title))
    conn.close()
    total = len(filtered)
    rows = filtered[offset:offset + limit]
    if not rows:
        print("No active outside-project Codex sessions found")
    else:
        for sid, ts, model, cwd_val, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            clean_title = " ".join(str(title).split())[:80]
            clean_cwd = " ".join(str(cwd_val).split())
            print(f"{sid} | {dt} | {model or 'default'} | {clean_cwd} | {clean_title}")
        remaining = total - offset - len(rows)
        if remaining > 0:
            print(f"... (more: {remaining}, next_offset: {offset + len(rows)}, total: {total})")
elif list_mode == "all":
    total = cur.execute(
        f"SELECT COUNT(*) FROM threads WHERE archived = 0 {model_filter}"
    ).fetchone()[0]
    cur.execute(
        f"""
        SELECT id, {ts_expr}, {model_expr}, COALESCE(cwd, ''), {title_expr}
        FROM threads
        WHERE archived = 0
          {model_filter}
        ORDER BY {ts_expr} DESC
        LIMIT ? OFFSET ?
        """,
        (limit, offset),
    )
    rows = cur.fetchall()
    conn.close()
    if not rows:
        print("No active Codex sessions found")
    else:
        for sid, ts, model, cwd_val, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            clean_title = " ".join(str(title).split())[:80]
            clean_cwd = " ".join(str(cwd_val).split())
            print(f"{sid} | {dt} | {model or 'default'} | {clean_cwd} | {clean_title}")
        remaining = total - offset - len(rows)
        if remaining > 0:
            print(f"... (more: {remaining}, next_offset: {offset + len(rows)}, total: {total})")
else:
    total = cur.execute(
        f"""
        SELECT COUNT(*)
        FROM threads
        WHERE archived = 0
          {model_filter}
          AND (cwd = ? OR rtrim(cwd, '/') = ?)
        """,
        (cwd_target, cwd_target.rstrip("/")),
    ).fetchone()[0]
    cur.execute(
        f"""
        SELECT id, {ts_expr}, {model_expr}, {title_expr}
        FROM threads
        WHERE archived = 0
          {model_filter}
          AND (cwd = ? OR rtrim(cwd, '/') = ?)
        ORDER BY {ts_expr} DESC
        LIMIT ? OFFSET ?
        """,
        (cwd_target, cwd_target.rstrip("/"), limit, offset),
    )
    rows = cur.fetchall()
    conn.close()
    if not rows:
        print(f"No active Codex sessions found for workspace: {cwd_target}")
    else:
        for sid, ts, model, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            clean_title = " ".join(str(title).split())[:80]
            print(f"{sid} | {dt} | {model or 'default'} | {clean_title}")
        remaining = total - offset - len(rows)
        if remaining > 0:
            print(f"... (more: {remaining}, next_offset: {offset + len(rows)}, total: {total})")
PY
  elif command -v sqlite3 >/dev/null 2>&1; then
    if [[ "$ALL_SESSIONS" == "1" ]]; then
      sqlite3 -readonly -separator ' | ' "$STATE_DB" \
        "SELECT id, strftime('%m-%d %H:%M', COALESCE(NULLIF(recency_at, 0), updated_at), 'unixepoch', 'localtime'), COALESCE(model, 'default'), COALESCE(cwd, ''), replace(replace(substr(COALESCE(NULLIF(name, ''), NULLIF(title, ''), preview, ''), 1, 80), char(10), ' '), char(13), ' ') FROM threads WHERE archived = 0 AND COALESCE(model, '') != 'codex-auto-review' ORDER BY COALESCE(NULLIF(recency_at, 0), updated_at) DESC LIMIT ${LIMIT} OFFSET ${OFFSET};" 2>/dev/null || \
      sqlite3 -readonly -separator ' | ' "$STATE_DB" \
        "SELECT id, strftime('%m-%d %H:%M', updated_at, 'unixepoch', 'localtime'), COALESCE(model, 'default'), COALESCE(cwd, ''), replace(replace(substr(COALESCE(NULLIF(title, ''), preview, ''), 1, 80), char(10), ' '), char(13), ' ') FROM threads WHERE archived = 0 AND COALESCE(model, '') != 'codex-auto-review' ORDER BY updated_at DESC LIMIT ${LIMIT} OFFSET ${OFFSET};"
    else
      ESCAPED_WS="${TARGET_WS//\'/\'\'}"
      sqlite3 -readonly -separator ' | ' "$STATE_DB" \
        "SELECT id, strftime('%m-%d %H:%M', COALESCE(NULLIF(recency_at, 0), updated_at), 'unixepoch', 'localtime'), COALESCE(model, 'default'), replace(replace(substr(COALESCE(NULLIF(name, ''), NULLIF(title, ''), preview, ''), 1, 80), char(10), ' '), char(13), ' ') FROM threads WHERE archived = 0 AND COALESCE(model, '') != 'codex-auto-review' AND rtrim(cwd, '/') = '${ESCAPED_WS%/}' ORDER BY COALESCE(NULLIF(recency_at, 0), updated_at) DESC LIMIT ${LIMIT} OFFSET ${OFFSET};" 2>/dev/null || \
      sqlite3 -readonly -separator ' | ' "$STATE_DB" \
        "SELECT id, strftime('%m-%d %H:%M', updated_at, 'unixepoch', 'localtime'), COALESCE(model, 'default'), replace(replace(substr(COALESCE(NULLIF(title, ''), preview, ''), 1, 80), char(10), ' '), char(13), ' ') FROM threads WHERE archived = 0 AND COALESCE(model, '') != 'codex-auto-review' AND rtrim(cwd, '/') = '${ESCAPED_WS%/}' ORDER BY updated_at DESC LIMIT ${LIMIT} OFFSET ${OFFSET};"
    fi
  else
    echo "ERROR: Neither python3 nor sqlite3 is available to read $STATE_DB" >&2
    exit 127
  fi
  exit 0
fi

if [[ "$MODE" == "show-session" ]]; then
  [[ $# -ge 1 ]] || usage
  TARGET_SID="$1"
  shift
  TURNS="10"
  SYNC_RUN_ID=""
  SYNC_MODEL=""
  SYNC_EFFORT=""
  SYNC_TIER=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --turns)
        [[ $# -ge 2 ]] || { echo "ERROR: --turns requires a positive integer" >&2; exit 2; }
        TURNS="$2"
        shift 2
        ;;
      --sync-run-id|--run-id)
        [[ $# -ge 2 ]] || { echo "ERROR: $1 requires a value" >&2; exit 2; }
        SYNC_RUN_ID="$2"
        shift 2
        ;;
      --model|-m)
        [[ $# -ge 2 ]] || { echo "ERROR: $1 requires a value" >&2; exit 2; }
        SYNC_MODEL="$2"
        shift 2
        ;;
      --effort)
        [[ $# -ge 2 ]] || { echo "ERROR: --effort requires a value" >&2; exit 2; }
        SYNC_EFFORT="$2"
        shift 2
        ;;
      --tier)
        [[ $# -ge 2 ]] || { echo "ERROR: --tier requires a value" >&2; exit 2; }
        SYNC_TIER="$2"
        shift 2
        ;;
      *) echo "ERROR: Unknown option '$1' for show-session" >&2; usage ;;
    esac
  done
  if ! [[ "$TURNS" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: --turns must be a positive integer, got '$TURNS'" >&2
    exit 2
  fi
  STATE_DB="${CODEX_DIR}/state_5.sqlite"
  if [[ ! -f "$STATE_DB" ]]; then
    echo "ERROR: Codex session database not found at: $STATE_DB" >&2
    exit 2
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: python3 is required for show-session." >&2
    exit 127
  fi
  STATUS_PATH="${CODEX_DIR}/antigravity-codex-status.json" \
  SYNC_RUN_ID="$SYNC_RUN_ID" SYNC_MODEL="$SYNC_MODEL" SYNC_EFFORT="$SYNC_EFFORT" SYNC_TIER="$SYNC_TIER" \
  python3 - "$STATE_DB" "$TARGET_SID" "$TURNS" <<'PY'
import json, os, sqlite3, sys, time
try:
    import fcntl
except Exception:
    fcntl = None
db_path, sid, max_turns = sys.argv[1], sys.argv[2], int(sys.argv[3])
try:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro&immutable=1", uri=True)
cols = {r[1] for r in conn.execute("PRAGMA table_info(threads)").fetchall()}
if not {"id", "rollout_path", "cwd"}.issubset(cols):
    conn.close()
    sys.stderr.write("ERROR: state_5.sqlite threads table is missing required columns for show-session.\n")
    sys.exit(2)
title_parts = [f"NULLIF({c}, '')" for c in ("name", "title", "preview") if c in cols]
title_expr = f"COALESCE({', '.join(title_parts)}, '')" if title_parts else "''"
model_expr = "COALESCE(model, '')" if "model" in cols else "''"
row = conn.execute(f"SELECT rollout_path, cwd, {title_expr}, {model_expr} FROM threads WHERE id = ?", (sid,)).fetchone()
conn.close()
if not row:
    sys.stderr.write(f"ERROR: Session ID not found in state_5.sqlite: {sid}\n")
    sys.exit(2)
rollout_path, cwd, title, model = row

if not rollout_path or not os.path.isfile(rollout_path):
    # Detect sandbox EPERM/EACCES before claiming the file does not exist on disk
    if rollout_path:
        try:
            os.stat(rollout_path)
        except PermissionError:
            sys.stderr.write(f"ERROR: Permission denied reading Codex transcript (sandbox blocked): {rollout_path}\n")
            sys.exit(1)
        except OSError:
            pass
    # Codex Desktop compresses older rollouts as .jsonl.zst right beside the original path
    if rollout_path and os.path.isfile(rollout_path + ".zst"):
        rollout_path = rollout_path + ".zst"
    else:
        # Fallback: scan CODEX_DIR/sessions/**/rollout-*<sid>*.jsonl(.zst) (mirrors Sidecar server.mjs)
        sessions_root = os.path.join(os.path.dirname(db_path), "sessions")
        best_path, best_mtime = "", -1.0
        if os.path.isdir(sessions_root):
            try:
                os.listdir(sessions_root)
            except PermissionError:
                sys.stderr.write(f"ERROR: Permission denied listing Codex sessions directory (sandbox blocked): {sessions_root}\n")
                sys.exit(1)
            for root, _, files in os.walk(sessions_root):
                for fn in files:
                    if (fn.endswith(".jsonl") or fn.endswith(".jsonl.zst")) and sid in fn:
                        full = os.path.join(root, fn)
                        try:
                            st_info = os.stat(full)
                            if st_info.st_size > 0 and st_info.st_mtime > best_mtime:
                                best_mtime = st_info.st_mtime
                                best_path = full
                        except Exception:
                            pass
        if best_path:
            rollout_path = best_path

SKIP_PREFIXES = (
    "# AGENTS.md instructions for ",
    "<environment_context>",
    "<INSTRUCTIONS>",
    "<permissions instructions>",
    "<app-context>",
    "<collaboration_mode>",
)

def iter_rollout_lines(path):
    if not path.endswith(".zst"):
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                yield line
        return
    # 1. Python 3.14+ stdlib compression.zstd or third-party zstandard
    try:
        from compression import zstd as _zstd
        data = _zstd.decompress(open(path, "rb").read()).decode("utf-8", errors="replace")
        for line in data.splitlines():
            yield line
        return
    except Exception:
        pass
    try:
        import zstandard as _zstandard
        with open(path, "rb") as fh:
            data = _zstandard.ZstdDecompressor().stream_reader(fh).read().decode("utf-8", errors="replace")
        for line in data.splitlines():
            yield line
        return
    except Exception:
        pass
    # 2. zstd CLI or Node.js built-in zlib.zstdDecompressSync
    import subprocess
    for cmd in (
        ["zstd", "-dc", path],
        ["/opt/homebrew/bin/zstd", "-dc", path],
        ["/usr/local/bin/zstd", "-dc", path],
        ["node", "-e", "const fs=require('fs'),z=require('zlib');process.stdout.write(z.zstdDecompressSync(fs.readFileSync(process.argv[1])))", path],
    ):
        try:
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=15)
            if proc.returncode == 0 and proc.stdout:
                for line in proc.stdout.decode("utf-8", errors="replace").splitlines():
                    yield line
                return
        except Exception:
            pass

msgs = []
rollout_exists = bool(rollout_path and os.path.isfile(rollout_path))
if rollout_exists:
    for raw in iter_rollout_lines(rollout_path):
            if '"response_item"' not in raw or '"message"' not in raw:
                continue
            line = raw.strip()
            if not line.startswith("{"):
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if obj.get("type") != "response_item":
                continue
            payload = obj.get("payload") or {}
            if payload.get("type") != "message":
                continue
            role = payload.get("role")
            if role not in ("user", "assistant"):
                continue
            parts = []
            for item in (payload.get("content") or []):
                if isinstance(item, dict) and item.get("type") in ("input_text", "output_text", "text"):
                    t = (item.get("text") or "").strip()
                    if t:
                        parts.append(t)
            text = "\n".join(parts).strip()
            if not text:
                continue
            if role == "user" and any(text.startswith(sp) for sp in SKIP_PREFIXES):
                continue
            if len(text) > 1200:
                text = text[:1200] + "... [truncated]"
            msgs.append((role, text))

selected = msgs[-max_turns:] if rollout_exists else []
imported_turns = len(selected)

sync_run_id = os.environ.get("SYNC_RUN_ID", "").strip()
if sync_run_id:
    p = os.environ["STATUS_PATH"]
    wlock_p = p + ".write.lock"
    wlock_fd = None
    os.makedirs(os.path.dirname(p), exist_ok=True)
    try:
        _lock_timeout = max(0.05, float(os.environ.get("CODEX_STATUS_LOCK_TIMEOUT_S", "3.0")))
    except Exception:
        _lock_timeout = 3.0
    _dl = time.monotonic() + _lock_timeout
    while time.monotonic() < _dl:
        try:
            wlock_fd = os.open(wlock_p, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            os.write(wlock_fd, f"{os.getpid()}\n".encode("ascii"))
            break
        except FileExistsError:
            try:
                if time.time() - os.path.getmtime(wlock_p) > 15.0:
                    os.unlink(wlock_p)
                    continue
            except OSError:
                pass
            time.sleep(0.02)
    if wlock_fd is None:
        sys.stderr.write(f"ERROR: Timed out acquiring status lock: {wlock_p}\n")
        sys.exit(1)
    try:
        now = int(time.time())
        store = {}
        if os.path.isfile(p):
            try:
                raw = json.load(open(p, "r", encoding="utf-8")) or {}
                if isinstance(raw, dict) and raw.get("schema_version") == 2 and isinstance(raw.get("runs"), dict):
                    store = raw
            except Exception:
                store = {}
        runs = store.get("runs") if isinstance(store.get("runs"), dict) else {}
        ws_key = (os.path.realpath(cwd).rstrip("/") or cwd) if cwd else ""
        runs[sync_run_id] = {
            "run_id": sync_run_id,
            "binding_id": f"bind-{int(time.time() * 1000)}-{os.getpid()}",
            "ws_key": ws_key,
            "status": "ready",
            "mode": "locked",
            "workspace": cwd,
            "project_name": os.path.basename(cwd.rstrip("/")) if cwd else "",
            "session_id": sid,
            "session_title": title or "",
            "imported_turns": imported_turns,
            "model": os.environ.get("SYNC_MODEL", ""),
            "effort": os.environ.get("SYNC_EFFORT", ""),
            "tier": os.environ.get("SYNC_TIER", ""),
            "started_at": None,
            "finished_at": now,
            "duration_s": None,
            "exit_code": None,
            "usage": "",
            "git_status": "",
            "git_diff_stat": "",
            "summary_preview": "",
            "events_file": "",
            "updated_at": now,
        }
        running_keys = [k for k, v in runs.items() if isinstance(v, dict) and v.get("status") == "running"]
        active_key = running_keys[0] if running_keys else sync_run_id
        if len(runs) > 16:
            keep = sorted(runs.keys(), key=lambda k: (1 if runs[k].get("status") == "running" else 0, runs[k].get("updated_at") or 0), reverse=True)[:16]
            runs = {k: runs[k] for k in keep}
        out = {"schema_version": 2, "active_key": active_key, "updated_at": now, "runs": runs}
        tmp = p + ".tmp." + str(os.getpid())
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=2)
        os.replace(tmp, p)
    finally:
        if wlock_fd is not None:
            try:
                os.close(wlock_fd)
            except Exception:
                pass
            try:
                os.unlink(wlock_p)
            except Exception:
                pass

print(f"=== Codex Session Context: {sid} ===")
print(f"Workspace: {cwd}")
if title:
    print(f"Title: {title}")
if model:
    print(f"Model: {model}")
if not rollout_exists:
    print("(Rollout transcript file not found on disk)")
    sys.exit(0)
selected = msgs[-max_turns:]
print(f"Showing last {len(selected)} of {len(msgs)} message(s):")
print("")
for role, text in selected:
    print(f"[{role.upper()}] {text}")
    print("---")
PY
  exit 0
fi

if [[ $# -lt 1 ]]; then
  usage
fi

WORKSPACE_DIR="$1"
shift

INPUT_FILE=""
OUTPUT_FILE=""
PROMPT_TEXT=""
SESSION_ID=""
ALLOW_LAST="0"
MODEL="${CODEX_MODEL:-}"
EFFORT="${CODEX_EFFORT:-}"
TIER="${CODEX_TIER:-}"
ISOLATE="${CODEX_ISOLATE:-1}"
USE_WORKTREE="0"
USE_STRUCTURED="0"
SCHEMA_FILE=""
ADVERSARIAL="0"
BASE_REF=""
IMAGES=()
CONV_ID="${CODEX_CONV_ID:-}"
QUIT_APP_ON_LOCK="${CODEX_QUIT_APP_ON_LOCK:-0}"
QUEUE_ON_LOCK="${CODEX_QUEUE_ON_LOCK:-1}"
VERBOSE="${CODEX_VERBOSE:-0}"

# Optional positional args: <input_file> [output_last_message_file] (when not starting with --)
if [[ $# -gt 0 ]] && [[ "$1" != --* ]]; then
  INPUT_FILE="$1"
  shift
fi
if [[ $# -gt 0 ]] && [[ "$1" != --* ]]; then
  OUTPUT_FILE="$1"
  shift
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prompt|-p)
      [[ $# -ge 2 ]] || { echo "ERROR: --prompt requires a value" >&2; exit 2; }
      PROMPT_TEXT="$2"
      shift 2
      ;;
    --output|-o)
      [[ $# -ge 2 ]] || { echo "ERROR: --output requires a file path" >&2; exit 2; }
      OUTPUT_FILE="$2"
      shift 2
      ;;
    --model|-m)
      [[ $# -ge 2 ]] || { echo "ERROR: --model requires a value" >&2; exit 2; }
      MODEL="$2"
      shift 2
      ;;
    --effort)
      [[ $# -ge 2 ]] || { echo "ERROR: --effort requires a value" >&2; exit 2; }
      EFFORT="$2"
      shift 2
      ;;
    --tier)
      [[ $# -ge 2 ]] || { echo "ERROR: --tier requires a value" >&2; exit 2; }
      TIER="$2"
      shift 2
      ;;
    --session)
      [[ $# -ge 2 ]] || { echo "ERROR: --session requires a value" >&2; exit 2; }
      SESSION_ID="$2"
      shift 2
      ;;
    --conv-id)
      [[ $# -ge 2 ]] || { echo "ERROR: --conv-id requires a value" >&2; exit 2; }
      CONV_ID="$2"
      shift 2
      ;;
    --last)
      ALLOW_LAST="1"
      shift
      ;;
    --worktree)
      USE_WORKTREE="1"
      shift
      ;;
    --structured)
      USE_STRUCTURED="1"
      shift
      ;;
    --schema)
      [[ $# -ge 2 ]] || { echo "ERROR: --schema requires a file path" >&2; exit 2; }
      SCHEMA_FILE="$2"
      shift 2
      ;;
    --adversarial)
      ADVERSARIAL="1"
      shift
      ;;
    --base)
      [[ $# -ge 2 ]] || { echo "ERROR: --base requires a Git branch or ref" >&2; exit 2; }
      BASE_REF="$2"
      shift 2
      ;;
    --image|-i)
      [[ $# -ge 2 ]] || { echo "ERROR: --image requires a file path" >&2; exit 2; }
      IMAGES+=("$2")
      shift 2
      ;;
    --no-isolate)
      ISOLATE="0"
      shift
      ;;
    --quit-app-on-lock)
      QUIT_APP_ON_LOCK="1"
      shift
      ;;
    --queue-on-lock)
      QUEUE_ON_LOCK="1"
      shift
      ;;
    --no-queue-on-lock)
      QUEUE_ON_LOCK="0"
      shift
      ;;
    --verbose)
      VERBOSE="1"
      shift
      ;;
    *)
      echo "ERROR: Unknown option '$1'" >&2
      usage
      ;;
  esac
done

# Normalize user-facing alias 'fast' -> 'priority'
if [[ "$TIER" == "fast" ]]; then
  TIER="priority"
fi

# Validate and resolve --image paths upfront (before changing working directory)
IMAGE_FLAGS=()
if [[ ${#IMAGES[@]} -gt 0 ]]; then
  for _img in "${IMAGES[@]}"; do
    if [[ ! -f "$_img" ]]; then
      echo "ERROR: Image file does not exist: $_img" >&2
      exit 2
    fi
    _img_abs="$(cd "$(dirname "$_img")" && pwd)/$(basename "$_img")"
    IMAGE_FLAGS+=(--image "$_img_abs")
  done
fi

# Hard guard: if this host conversation is locked to 'antigravity-only' mode,
# refuse to invoke Codex CLI (execute / review / resume / fork) to guarantee zero Codex quota usage.
if [[ -n "$CONV_ID" ]]; then
  _AGY_STATUS_FILE="${CODEX_DIR}/antigravity-codex-status.json"
  _AGY_PY="$(find_python 2>/dev/null || true)"
  RUN_BINDING_ID=""
  if [[ -f "$_AGY_STATUS_FILE" ]] && [[ -n "$_AGY_PY" ]]; then
    _CONV_META="$(STATUS_PATH="$_AGY_STATUS_FILE" CHK_CONV="$CONV_ID" "$_AGY_PY" - <<'PY' 2>/dev/null || true
import json, os
try:
    d = json.load(open(os.environ["STATUS_PATH"], "r", encoding="utf-8"))
    v = (d.get("runs") or {}).get(os.environ["CHK_CONV"])
    if isinstance(v, dict) and v.get("status") != "exited":
        is_agy = "1" if v.get("model") == "antigravity-only" else "0"
        bid = str(v.get("binding_id") or "")
        print(f"{is_agy}|{bid}")
except Exception:
    pass
PY
)"
    _IS_AGY_ONLY="${_CONV_META%%|*}"
    if [[ "$_CONV_META" == *"|"* ]]; then
      RUN_BINDING_ID="${_CONV_META#*|}"
    fi
    if [[ "$_IS_AGY_ONLY" == "1" ]]; then
      echo "ERROR: Conversation '${CONV_ID}' is locked to 'antigravity-only' mode. Refusing to invoke Codex CLI (zero Codex quota guarantee). Re-run /codex to switch back to Codex collaboration." >&2
      exit 5
    fi
  fi
fi

if ! command -v codex >/dev/null 2>&1; then
  echo "ERROR: 'codex' CLI not found in PATH. Install it via: npm install -g @openai/codex" >&2
  exit 127
fi

if [[ ! -d "$WORKSPACE_DIR" ]]; then
  echo "ERROR: Workspace directory does not exist: $WORKSPACE_DIR" >&2
  exit 2
fi

TMP_PROMPT_FILE=""
cleanup_tmp_prompt() {
  if [[ -n "$TMP_PROMPT_FILE" ]] && [[ -f "$TMP_PROMPT_FILE" ]]; then
    rm -f "$TMP_PROMPT_FILE"
  fi
}
trap cleanup_tmp_prompt EXIT

if [[ "$ADVERSARIAL" == "1" ]] || [[ -n "$BASE_REF" ]]; then
  if [[ "$MODE" != "review" ]]; then
    echo "ERROR: --adversarial and --base are only supported with 'review'." >&2
    exit 2
  fi
fi

# Allow 'review --base <ref>' (or '--adversarial') without an explicit spec file
if [[ "$MODE" == "review" ]] && [[ -z "$INPUT_FILE" ]] && [[ -z "$PROMPT_TEXT" ]] && [[ -n "$BASE_REF" ]]; then
  PROMPT_TEXT="Review all changes in git diff ${BASE_REF}...HEAD (and any uncommitted changes in the working tree)."
fi

if [[ -n "$PROMPT_TEXT" ]]; then
  if [[ -n "$INPUT_FILE" ]] && [[ "$INPUT_FILE" != "-" ]]; then
    echo "ERROR: Input file and --prompt are mutually exclusive." >&2
    exit 2
  fi
  TMP_PROMPT_FILE="$(mktemp "${TMPDIR:-/tmp}/codex-prompt.XXXXXX")"
  printf '%s\n' "$PROMPT_TEXT" > "$TMP_PROMPT_FILE"
  INPUT_FILE="$TMP_PROMPT_FILE"
fi

if [[ -z "$INPUT_FILE" ]] || [[ ! -f "$INPUT_FILE" ]] || [[ ! -s "$INPUT_FILE" ]]; then
  echo "ERROR: Input plan/instructions file is missing or empty (or pass --prompt <text>): ${INPUT_FILE:-<none>}" >&2
  exit 2
fi

# Resolve relative WORKSPACE_DIR / INPUT_FILE / OUTPUT_FILE paths before changing directory
WORKSPACE_DIR="$(cd "$WORKSPACE_DIR" && pwd)"
if [[ "$INPUT_FILE" != /* ]]; then
  INPUT_FILE="$(cd "$(dirname "$INPUT_FILE")" && pwd)/$(basename "$INPUT_FILE")"
fi

# Portable BSD (macOS) & GNU (Linux) unique temp directory when OUTPUT_FILE is omitted
# (and always for internal review logs/events/session files so review never touches sibling user files).
TMP_RUN_DIR=""
if [[ -n "$OUTPUT_FILE" ]]; then
  mkdir -p "$(dirname "$OUTPUT_FILE")"
  if [[ "$OUTPUT_FILE" != /* ]]; then
    OUTPUT_FILE="$(cd "$(dirname "$OUTPUT_FILE")" && pwd)/$(basename "$OUTPUT_FILE")"
  fi
  if [[ "$MODE" == "review" ]]; then
    if [[ -e "$OUTPUT_FILE" ]]; then
      echo "ERROR: Refusing to overwrite existing file in read-only review mode: $OUTPUT_FILE (choose a new output path or omit it to use a temporary directory)." >&2
      exit 2
    fi
    TMP_RUN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/codex-review.XXXXXX")"
    LOG_FILE="${TMP_RUN_DIR}/last_message.log"
    EVENTS_FILE="${TMP_RUN_DIR}/last_message.events.jsonl"
    SESSION_FILE="${TMP_RUN_DIR}/last_message.session_id"
  else
    LOG_FILE="${OUTPUT_FILE%.*}.log"
    EVENTS_FILE="${OUTPUT_FILE%.*}.events.jsonl"
    SESSION_FILE="${OUTPUT_FILE%.*}.session_id"
  fi
else
  TMP_RUN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/codex-run.XXXXXX")"
  OUTPUT_FILE="${TMP_RUN_DIR}/last_message.md"
  LOG_FILE="${TMP_RUN_DIR}/last_message.log"
  EVENTS_FILE="${TMP_RUN_DIR}/last_message.events.jsonl"
  SESSION_FILE="${TMP_RUN_DIR}/last_message.session_id"
fi
OUT_FLAGS=(-o "$OUTPUT_FILE")

cd "$WORKSPACE_DIR"

IS_GIT_REPO=0
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  IS_GIT_REPO=1
  GIT_FLAGS=()
else
  GIT_FLAGS=(--skip-git-repo-check)
fi

EXEC_HELP="$(get_codex_exec_help)"

# Enable structured JSONL event stream when supported so stdout (events) and stderr (diagnostics) stay separated
USE_JSON_EVENTS=0
JSON_FLAGS=()
if echo "$EXEC_HELP" | grep -q -- '--json'; then
  USE_JSON_EVENTS=1
  JSON_FLAGS=(--json)
fi

# Approval / sandbox flags based on mode (--approve-for-me already implies workspace-write and conflicts with -s)
if [[ "$MODE" == "review" ]]; then
  APPROVAL_FLAGS=(-s read-only)
elif echo "$EXEC_HELP" | grep -q -- '--approve-for-me'; then
  APPROVAL_FLAGS=(--approve-for-me)
else
  APPROVAL_FLAGS=(--full-auto)
fi

# Fail-closed --worktree check: never silently fall back to the main workspace when isolation was requested
WORKTREE_FLAGS=()
if [[ "$USE_WORKTREE" == "1" ]]; then
  if [[ "$MODE" != "execute" ]]; then
    echo "ERROR: --worktree is only supported with 'execute'." >&2
    exit 2
  fi
  if [[ "$IS_GIT_REPO" -ne 1 ]]; then
    echo "ERROR: --worktree requires a Git repository, but '$WORKSPACE_DIR' is not inside a Git work tree." >&2
    exit 2
  fi
  if ! echo "$EXEC_HELP" | grep -q -- '--worktree'; then
    echo "ERROR: --worktree was requested, but the installed codex CLI does not support --worktree. Refusing to fall back to the main workspace." >&2
    exit 2
  fi
  WORKTREE_FLAGS=(--worktree)
fi

# Structured JSON output schema (--structured uses bundled report.schema.json, or custom --schema <file>)
SCHEMA_FLAGS=()
if [[ "$USE_STRUCTURED" == "1" ]] || [[ -n "$SCHEMA_FILE" ]]; then
  if [[ "$MODE" != "execute" ]] && [[ "$MODE" != "review" ]]; then
    echo "ERROR: --structured / --schema is only supported with 'execute' or 'review'." >&2
    exit 2
  fi
  if [[ -z "$SCHEMA_FILE" ]]; then
    SCHEMA_FILE="${SCRIPT_DIR}/../resources/report.schema.json"
  fi
  if [[ ! -f "$SCHEMA_FILE" ]]; then
    echo "ERROR: Output schema file does not exist: $SCHEMA_FILE" >&2
    exit 2
  fi
  if ! echo "$EXEC_HELP" | grep -q -- '--output-schema'; then
    echo "ERROR: --structured / --schema was requested, but the installed codex CLI does not support --output-schema." >&2
    exit 2
  fi
  SCHEMA_FLAGS=(--output-schema "$SCHEMA_FILE")
fi

BASE_DIFF_CONTEXT=""
if [[ -n "$BASE_REF" ]]; then
  if [[ "$IS_GIT_REPO" -ne 1 ]]; then
    echo "ERROR: --base requires a Git repository, but '$WORKSPACE_DIR' is not inside a Git work tree." >&2
    exit 2
  fi
  if ! git rev-parse --verify "${BASE_REF}^{commit}" >/dev/null 2>&1; then
    echo "ERROR: --base ref '${BASE_REF}' does not exist in this Git repository." >&2
    exit 2
  fi
  BASE_DIFF_STAT="$(git diff --stat "${BASE_REF}...HEAD" 2>/dev/null | head -n 40 || true)"
  BASE_DIFF_CONTEXT=" Focus specifically on changes relative to base ref '${BASE_REF}' (inspect 'git diff ${BASE_REF}...HEAD' and any uncommitted changes). Diff stat summary: ${BASE_DIFF_STAT:-no committed diff vs ${BASE_REF}}."
fi

# Whitelist isolation (--ignore-user-config): skip desktop plugins & MCPs while keeping auth.json
ISOLATE_FLAGS=()
CFG_PROVIDER="$(read_toml_top_level "model_provider" "$CONFIG_FILE")"
if [[ "$ISOLATE" == "1" ]] && echo "$EXEC_HELP" | grep -q -- '--ignore-user-config'; then
  # Only isolate automatically when using default/openai provider so custom provider blocks remain intact
  if [[ -z "$CFG_PROVIDER" ]] || [[ "$CFG_PROVIDER" == "openai" ]]; then
    ISOLATE_FLAGS=(--ignore-user-config)
    [[ -z "$MODEL" ]]  && MODEL="$(read_toml_top_level "model" "$CONFIG_FILE")"
    [[ -z "$EFFORT" ]] && EFFORT="$(read_toml_top_level "model_reasoning_effort" "$CONFIG_FILE")"
    [[ -z "$TIER" ]]   && TIER="$(read_toml_top_level "service_tier" "$CONFIG_FILE")"
    if has_toml_feature_true "respect_system_proxy" "$CONFIG_FILE"; then
      ISOLATE_FLAGS+=(-c "features.respect_system_proxy=true")
    fi
  else
    echo "==> [Codex Engineer] Custom model_provider='${CFG_PROVIDER}' detected; loading full ~/.codex/config.toml"
  fi
fi

# Build model / reasoning effort / service tier flags
OVERRIDE_FLAGS=()
OVERRIDE_DESC=()
if [[ -n "$MODEL" ]]; then
  OVERRIDE_FLAGS+=(-m "$MODEL")
  OVERRIDE_DESC+=("model=${MODEL}")
fi
if [[ -n "$EFFORT" ]]; then
  OVERRIDE_FLAGS+=(-c "model_reasoning_effort=\"${EFFORT}\"")
  OVERRIDE_DESC+=("effort=${EFFORT}")
fi
if [[ -n "$TIER" ]]; then
  OVERRIDE_FLAGS+=(-c "service_tier=\"${TIER}\"")
  OVERRIDE_DESC+=("tier=${TIER}")
fi
if [[ ${#ISOLATE_FLAGS[@]} -gt 0 ]]; then
  OVERRIDE_DESC+=("isolated=on")
fi
if [[ ${#WORKTREE_FLAGS[@]} -gt 0 ]]; then
  OVERRIDE_DESC+=("worktree=on")
fi
if [[ ${#SCHEMA_FLAGS[@]} -gt 0 ]]; then
  OVERRIDE_DESC+=("schema=on")
fi
if [[ "$ADVERSARIAL" == "1" ]]; then
  OVERRIDE_DESC+=("adversarial=on")
fi
if [[ -n "$BASE_REF" ]]; then
  OVERRIDE_DESC+=("base=${BASE_REF}")
fi

release_codex_app_lock() {
  if [[ -n "${CODEX_RELEASE_LOCK_CMD:-}" ]]; then
    eval "$CODEX_RELEASE_LOCK_CMD" || true
    return 0
  fi
  case "$(uname -s 2>/dev/null || echo unknown)" in
    Darwin)
      local app_server_procs has_codex_app=0 has_chatgpt_app=0 has_unknown_app=0 target_app="" proc_line=""
      app_server_procs="$(ps -eo args= 2>/dev/null | grep -E '(^|/|")codex("|[[:space:]]|$).*app-server' | grep -v grep || true)"
      if [[ -z "$app_server_procs" ]]; then
        echo "==> [Codex Engineer] No active codex app-server process detected; skipping app quit." >&2
        return 0
      fi
      while IFS= read -r proc_line; do
        [[ -n "$proc_line" ]] || continue
        if printf '%s\n' "$proc_line" | grep -q 'Codex\.app'; then
          has_codex_app=1
        elif printf '%s\n' "$proc_line" | grep -q 'ChatGPT\.app'; then
          has_chatgpt_app=1
        else
          has_unknown_app=1
        fi
      done <<< "$app_server_procs"

      if [[ "$has_unknown_app" -eq 1 ]]; then
        echo "==> [Codex Engineer] Unattributed codex app-server process detected alongside candidate apps; refusing to guess which holds the lock. Please release the lock manually or use 'fork'." >&2
        return 0
      elif [[ "$has_codex_app" -eq 1 ]] && [[ "$has_chatgpt_app" -eq 1 ]]; then
        echo "==> [Codex Engineer] Both Codex.app and ChatGPT.app app-server processes are running; refusing to guess which holds the lock. Please close the active app manually or use 'fork'." >&2
        return 0
      elif [[ "$has_codex_app" -eq 1 ]]; then
        target_app="Codex"
      elif [[ "$has_chatgpt_app" -eq 1 ]]; then
        target_app="ChatGPT"
      else
        echo "==> [Codex Engineer] Active codex app-server could not be uniquely attributed to Codex.app or ChatGPT.app; refusing to close desktop apps automatically. Please release the lock manually or use 'fork'." >&2
        return 0
      fi

      echo "==> [Codex Engineer] Identified lock holder app: ${target_app}" >&2
      osascript -e "if application \"${target_app}\" is running then tell application \"${target_app}\" to quit" >/dev/null 2>&1 || true

      local waited=0
      while [[ "$waited" -lt 12 ]]; do
        if ! ps -eo args= 2>/dev/null | grep -E '(^|/|")codex("|[[:space:]]|$).*app-server' | grep -qv grep; then
          break
        fi
        sleep 0.5
        waited=$((waited + 1))
      done
      ;;
    Linux)
      local pids pid_count
      pids="$(pgrep -u "$(id -u)" -f '(^|/)codex([[:space:]]|$).*app-server' 2>/dev/null || true)"
      pid_count="$(printf '%s\n' "$pids" | awk 'NF { c++ } END { print c + 0 }')"
      if [[ "$pid_count" -eq 1 ]]; then
        echo "==> [Codex Engineer] Identified single codex app-server PID (${pids}); sending SIGTERM..." >&2
        kill -TERM "$pids" >/dev/null 2>&1 || true
        sleep 1
      elif [[ "$pid_count" -gt 1 ]]; then
        echo "==> [Codex Engineer] Multiple codex app-server processes detected (${pid_count}); refusing to terminate all of them. Please stop the lock holder manually or use 'fork'." >&2
      else
        echo "==> [Codex Engineer] No active codex app-server process detected; skipping lock release." >&2
      fi
      ;;
  esac
}

write_console_status() {
  local st="$1" sid="$2" start_t="$3" dur_s="$4" rc="$5" usage_s="$6" g_stat="$7" g_diff="$8"
  local status_path="${CODEX_DIR}/antigravity-codex-status.json"
  local py_bin=""
  py_bin="$(find_python 2>/dev/null || true)"
  [[ -n "$py_bin" ]] || return 0
  mkdir -p "$CODEX_DIR" 2>/dev/null || return 0
  STATUS_PATH="$status_path" \
  ST_RUN_ID="${RUN_ID:-run-${start_t:-0}-$$}" \
  ST_CONV_ID="${CONV_ID:-}" \
  ST_STATUS="$st" \
  ST_MODE="$MODE" \
  ST_WS="$WORKSPACE_DIR" \
  ST_PROJ="$(basename "$WORKSPACE_DIR")" \
  ST_SID="$sid" \
  ST_MODEL="${MODEL:-}" \
  ST_EFFORT="${EFFORT:-}" \
  ST_TIER="${TIER:-}" \
  ST_START="$start_t" \
  ST_DUR="$dur_s" \
  ST_RC="$rc" \
  ST_USAGE="$usage_s" \
  ST_GSTAT="$g_stat" \
  ST_GDIFF="$g_diff" \
  ST_OUTFILE="${OUTPUT_FILE:-}" \
  ST_EVENTS="${EVENTS_FILE:-}" \
  ST_BINDING_ID="${RUN_BINDING_ID:-}" \
  "$py_bin" - <<'PY' >/dev/null 2>&1 || true
import json, os, sys, time
try:
    import fcntl
except Exception:
    fcntl = None

p = os.environ["STATUS_PATH"]
wlock_p = p + ".write.lock"
wlock_fd = None
os.makedirs(os.path.dirname(p), exist_ok=True)
try:
    _lock_timeout = max(0.05, float(os.environ.get("CODEX_STATUS_LOCK_TIMEOUT_S", "3.0")))
except Exception:
    _lock_timeout = 3.0
_dl = time.monotonic() + _lock_timeout
while time.monotonic() < _dl:
    try:
        wlock_fd = os.open(wlock_p, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        os.write(wlock_fd, f"{os.getpid()}\n".encode("ascii"))
        break
    except FileExistsError:
        try:
            if time.time() - os.path.getmtime(wlock_p) > 15.0:
                os.unlink(wlock_p)
                continue
        except OSError:
            pass
        time.sleep(0.02)
if wlock_fd is None:
    sys.stderr.write(f"ERROR: Timed out acquiring status lock: {wlock_p}\n")
    sys.exit(1)
try:
    now = int(time.time())
    summary = ""
    of = os.environ.get("ST_OUTFILE", "")
    if os.environ["ST_STATUS"] != "running" and of and os.path.isfile(of):
        try:
            with open(of, "r", encoding="utf-8", errors="replace") as f:
                summary = f.read(600).strip()
        except Exception:
            pass
    def to_int(val):
        try:
            return int(val)
        except Exception:
            return None

    store = {}
    if os.path.isfile(p):
        try:
            with open(p, "r", encoding="utf-8") as f:
                raw = json.load(f) or {}
            if isinstance(raw, dict):
                if raw.get("schema_version") == 2 and isinstance(raw.get("runs"), dict):
                    store = raw
                elif raw.get("workspace"):
                    k0 = os.path.realpath(raw["workspace"]).rstrip("/") or raw["workspace"]
                    store = {"schema_version": 2, "active_key": k0, "updated_at": now, "runs": {k0: raw}}
        except Exception:
            store = {}

    runs = store.get("runs") if isinstance(store.get("runs"), dict) else {}
    cur_ws = os.environ["ST_WS"]
    ws_key = os.path.realpath(cur_ws).rstrip("/") or cur_ws
    run_key = os.environ.get("ST_RUN_ID", "") or ws_key
    cur_sid = os.environ.get("ST_SID", "")
    proj_name = os.environ["ST_PROJ"]
    sess_title = ""
    for v in runs.values():
        if not isinstance(v, dict):
            continue
        v_ws = v.get("ws_key") or (os.path.realpath(v["workspace"]).rstrip("/") if v.get("workspace") else "")
        if v_ws == ws_key:
            if v.get("project_name"):
                proj_name = v["project_name"]
            if cur_sid and v.get("session_id") == cur_sid and v.get("session_title"):
                sess_title = v["session_title"]

    child_binding_id = os.environ.get("ST_BINDING_ID", "").strip()
    entry = {
        "run_id": run_key,
        "conv_id": os.environ.get("ST_CONV_ID", ""),
        "binding_id": child_binding_id,
        "ws_key": ws_key,
        "status": os.environ["ST_STATUS"],
        "mode": os.environ["ST_MODE"],
        "workspace": cur_ws,
        "project_name": proj_name,
        "session_id": cur_sid,
        "session_title": sess_title,
        "model": os.environ.get("ST_MODEL", ""),
        "effort": os.environ.get("ST_EFFORT", ""),
        "tier": os.environ.get("ST_TIER", ""),
        "started_at": to_int(os.environ.get("ST_START", "")),
        "finished_at": None if os.environ["ST_STATUS"] == "running" else now,
        "duration_s": to_int(os.environ.get("ST_DUR", "")),
        "exit_code": to_int(os.environ.get("ST_RC", "")),
        "usage": os.environ.get("ST_USAGE", ""),
        "git_status": os.environ.get("ST_GSTAT", ""),
        "git_diff_stat": os.environ.get("ST_GDIFF", ""),
        "summary_preview": summary,
        "events_file": os.environ.get("ST_EVENTS", ""),
        "runner_pid": os.getppid() if os.environ["ST_STATUS"] == "running" else None,
        "updated_at": now,
    }
    runs[run_key] = entry
    conv_id_val = os.environ.get("ST_CONV_ID", "").strip()
    if conv_id_val and isinstance(runs.get(conv_id_val), dict):
        conv_entry = runs[conv_id_val]
        conv_ws = conv_entry.get("ws_key") or (os.path.realpath(conv_entry["workspace"]).rstrip("/") if conv_entry.get("workspace") else "")
        conv_bid = str(conv_entry.get("binding_id") or "").strip()
        exact_bid = bool(conv_bid and child_binding_id and conv_bid == child_binding_id)
        same_ws = (not conv_ws) or (conv_ws == ws_key)
        same_binding = exact_bid if conv_bid else ((entry.get("started_at") or 0) >= (conv_entry.get("updated_at") or 0))
        if conv_entry.get("status") != "exited" and same_binding:
            conv_entry["updated_at"] = max(conv_entry.get("updated_at") or 0, now)
            if cur_sid and not conv_entry.get("session_id") and (exact_bid or same_ws):
                conv_entry["session_id"] = cur_sid

    other_running = [k for k, v in runs.items() if k != run_key and isinstance(v, dict) and v.get("status") == "running"]
    if entry["status"] == "running":
        active_key = run_key
    elif other_running:
        other_running.sort(key=lambda k: runs[k].get("updated_at") or 0, reverse=True)
        active_key = other_running[0]
    else:
        active_key = run_key

    if len(runs) > 24:
        keep = sorted(
            runs.keys(),
            key=lambda k: (
                1 if runs[k].get("status") == "running" else 0,
                1 if (k.startswith("conv-") and runs[k].get("status") != "exited") else 0,
                runs[k].get("updated_at") or 0,
            ),
            reverse=True,
        )[:24]
        runs = {k: runs[k] for k in keep}

    out = {"schema_version": 2, "active_key": active_key, "updated_at": now, "runs": runs}
    tmp = p + ".tmp." + str(os.getpid())
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=2)
    os.replace(tmp, p)
finally:
    if wlock_fd is not None:
        try:
            os.close(wlock_fd)
        except Exception:
            pass
        try:
            os.unlink(wlock_p)
        except Exception:
            pass
PY
}

queue_and_wait_for_thread() {
  local sid="$1" ws="$2" in_file="$3" out_file="$4" ev_file="$5" lg_file="$6"
  local q_help=""
  q_help="$(codex queue --help </dev/null 2>&1 || true)"
  if ! printf '%s' "$q_help" | grep -q -- '--thread' || ! printf '%s' "$q_help" | grep -q -- '--message'; then
    return 2
  fi
  local has_resume="0"
  if printf '%s' "$q_help" | grep -q -- '--resume'; then
    has_resume="1"
  fi
  local has_queue_image="0"
  if printf '%s' "$q_help" | grep -q -- '--image'; then
    has_queue_image="1"
  fi
  local img_paths_nl=""
  if [[ ${#IMAGE_FLAGS[@]} -gt 0 ]]; then
    if [[ "$has_queue_image" != "1" ]]; then
      echo "==> [Codex Engineer] 'codex queue' does not support --image attachments; refusing to silently drop image(s)." >&2
      return 4
    fi
    local _idx=0
    while [[ $_idx -lt ${#IMAGE_FLAGS[@]} ]]; do
      if [[ "${IMAGE_FLAGS[$_idx]}" == "--image" ]] && [[ $((_idx + 1)) -lt ${#IMAGE_FLAGS[@]} ]]; then
        img_paths_nl="${img_paths_nl}${IMAGE_FLAGS[$((_idx + 1))]}"$'\n'
        _idx=$((_idx + 2))
      else
        _idx=$((_idx + 1))
      fi
    done
  fi
  local py_bin=""
  py_bin="$(find_python 2>/dev/null || true)"
  if [[ -z "$py_bin" ]]; then
    return 2
  fi
  local timeout_s="${CODEX_QUEUE_TIMEOUT_S:-600}"
  local poll_ms="${CODEX_QUEUE_POLL_MS:-800}"
  CODEX_QUEUE_IMAGES="$img_paths_nl" "$py_bin" - "$CODEX_DIR" "$sid" "$ws" "$in_file" "$out_file" "$ev_file" "$lg_file" "$has_resume" "$timeout_s" "$poll_ms" <<'PY'
import glob, json, os, secrets, sqlite3, subprocess, sys, time

codex_dir, sid, ws, in_file, out_file, ev_file, lg_file, has_resume, timeout_s_raw, poll_ms_raw = sys.argv[1:11]
timeout_s = max(5.0, float(timeout_s_raw or 600))
poll_s = max(0.05, float(poll_ms_raw or 800) / 1000.0)

def find_rollout_jsonl():
    sdb = os.path.join(codex_dir, "state_5.sqlite")
    if os.path.exists(sdb):
        try:
            try:
                conn = sqlite3.connect(f"file:{sdb}?mode=ro", uri=True)
                conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
            except sqlite3.OperationalError:
                conn = sqlite3.connect(f"file:{sdb}?mode=ro&immutable=1", uri=True)
            row = conn.execute("SELECT rollout_path FROM threads WHERE id = ?", (sid,)).fetchone()
            conn.close()
            if row and row[0]:
                rp = str(row[0])
                if rp.endswith(".jsonl") and os.path.isfile(rp):
                    return rp
                if rp.endswith(".jsonl.zst"):
                    plain = rp[:-4]
                    if os.path.isfile(plain):
                        return plain
        except Exception:
            pass
    matches = glob.glob(os.path.join(codex_dir, "sessions", "*", "*", "*", f"*{sid}*.jsonl"))
    if matches:
        matches.sort(key=lambda p: os.path.getmtime(p), reverse=True)
        return matches[0]
    return ""

def extract_text_from_msg(payload):
    content = payload.get("content")
    if isinstance(content, str):
        return content.strip()
    if isinstance(content, list):
        parts = []
        for c in content:
            if isinstance(c, dict):
                t = c.get("text") or c.get("output_text") or c.get("input_text") or ""
                if t:
                    parts.append(str(t))
        return "\n".join(parts).strip()
    return ""

rollout_path = find_rollout_jsonl()
baseline_offset = 0
if rollout_path and os.path.isfile(rollout_path):
    try:
        baseline_offset = os.path.getsize(rollout_path)
    except OSError:
        baseline_offset = 0

with open(in_file, "r", encoding="utf-8", errors="replace") as f:
    prompt_text = f.read().strip()

queue_nonce = secrets.token_hex(4)
queue_tag = f"[agy-q:{queue_nonce}]"
queued_message = f"{prompt_text}\n\n{queue_tag}" if prompt_text else queue_tag

cmd = ["codex", "queue"]
if has_resume == "1":
    cmd.append("--resume")
cmd.extend(["--thread", sid, "-C", ws, "--message", queued_message])
for _img in (os.environ.get("CODEX_QUEUE_IMAGES") or "").splitlines():
    _img = _img.strip()
    if _img:
        cmd.extend(["--image", _img])

proc = subprocess.run(cmd, cwd=ws, capture_output=True, text=True)
if proc.returncode != 0:
    msg = (proc.stderr or proc.stdout or "").strip()
    if msg:
        sys.stderr.write(f"==> [Codex Engineer] codex queue failed ({proc.returncode}): {msg}\n")
    sys.exit(3)

sys.stderr.write(f"==> [Codex Engineer] Thread is open in Codex Desktop; queued message via 'codex queue' ({queue_tag}) and waiting for Desktop completion...\n")
sys.stderr.flush()

deadline = time.monotonic() + timeout_s
offset = baseline_offset

def matches_queued_prompt(txt):
    return bool(txt and queue_tag in str(txt))

matched_prompt = False
active_turn_id = ""
target_turn_id = ""
last_assistant_msg = ""

while time.monotonic() < deadline:
    if not rollout_path or not os.path.isfile(rollout_path):
        rollout_path = find_rollout_jsonl()
        if rollout_path and os.path.isfile(rollout_path):
            offset = 0
    if rollout_path and os.path.isfile(rollout_path):
        try:
            size = os.path.getsize(rollout_path)
            if size < offset:
                offset = 0
            if size > offset:
                with open(rollout_path, "r", encoding="utf-8", errors="replace") as rf:
                    rf.seek(offset)
                    chunk = rf.read()
                    offset = rf.tell()
                for ln in chunk.splitlines():
                    ln = ln.strip()
                    if not ln or not ln.startswith("{"):
                        continue
                    try:
                        rec = json.loads(ln)
                    except Exception:
                        continue
                    rtype = rec.get("type")
                    payload = rec.get("payload") if isinstance(rec.get("payload"), dict) else {}
                    if rtype == "response_item" and payload.get("type") == "message":
                        role = payload.get("role")
                        txt = extract_text_from_msg(payload)
                        if role == "user" and not matched_prompt and matches_queued_prompt(txt):
                            matched_prompt = True
                            last_assistant_msg = ""
                            if active_turn_id:
                                target_turn_id = active_turn_id
                        elif role == "assistant" and matched_prompt and txt:
                            last_assistant_msg = txt
                    elif rtype == "event_msg":
                        pt = payload.get("type")
                        ev_tid = str(payload.get("turn_id") or payload.get("root_turn_id") or "").strip()
                        if pt == "task_started":
                            if ev_tid:
                                active_turn_id = ev_tid
                                if matched_prompt and not target_turn_id:
                                    target_turn_id = ev_tid
                        elif pt == "user_message" and not matched_prompt:
                            umsg = payload.get("message") or payload.get("text") or ""
                            if matches_queued_prompt(umsg):
                                matched_prompt = True
                                last_assistant_msg = ""
                                if active_turn_id:
                                    target_turn_id = active_turn_id
                        elif pt == "agent_message" and matched_prompt and payload.get("message"):
                            last_assistant_msg = str(payload.get("message")).strip()
                        elif pt == "task_complete":
                            if not matched_prompt:
                                active_turn_id = ""
                                continue
                            if target_turn_id and ev_tid and ev_tid != target_turn_id:
                                continue
                            final_msg = str(payload.get("last_agent_message") or last_assistant_msg or "").strip()
                            if out_file:
                                os.makedirs(os.path.dirname(os.path.abspath(out_file)), exist_ok=True)
                                with open(out_file, "w", encoding="utf-8") as of:
                                    of.write(final_msg + ("\n" if final_msg else ""))
                            if ev_file:
                                try:
                                    with open(ev_file, "w", encoding="utf-8") as ef:
                                        ef.write(json.dumps({"type": "thread.started", "thread_id": sid}) + "\n")
                                        ef.write(json.dumps({"type": "turn.completed", "via": "codex_queue", "turn_id": target_turn_id or ev_tid}) + "\n")
                                except Exception:
                                    pass
                            sys.exit(0)
                        elif pt == "turn_aborted":
                            if not matched_prompt:
                                active_turn_id = ""
                                continue
                            if target_turn_id and ev_tid and ev_tid != target_turn_id:
                                continue
                            sys.stderr.write("==> [Codex Engineer] Queued turn was aborted in Codex Desktop.\n")
                            sys.exit(130)
        except OSError:
            pass
    time.sleep(poll_s)

sys.stderr.write(f"ERROR: Timed out after {int(timeout_s)}s waiting for Codex Desktop to complete queued turn on thread {sid}.\n")
sys.exit(124)
PY
}

run_codex_cmd() {
  local exit_code=0
  local start_ts end_ts elapsed_s
  local attempt=1
  start_ts="$(date +%s)"
  RUN_ID="run-${start_ts}-$$"
  RUN_FINALIZED="0"
  CODEX_CHILD_PID=""
  write_console_status "running" "${SESSION_ID:-}" "$start_ts" "" "" "" "" ""
  _on_run_signal() {
    local sig_rc="${1:-143}"
    trap - INT TERM HUP
    if [[ -n "${CODEX_CHILD_PID:-}" ]]; then
      kill -TERM "$CODEX_CHILD_PID" 2>/dev/null || true
    fi
    if [[ "${RUN_FINALIZED:-0}" != "1" ]]; then
      RUN_FINALIZED="1"
      local sig_end sig_el
      sig_end="$(date +%s)"
      sig_el=$((sig_end - start_ts))
      write_console_status "cancelled" "${SESSION_ID:-}" "$start_ts" "$sig_el" "$sig_rc" "" "" ""
    fi
    exit "$sig_rc"
  }
  trap '_on_run_signal 130' INT
  trap '_on_run_signal 143' TERM
  trap '_on_run_signal 129' HUP

  # When the user explicitly confirmed --quit-app-on-lock for resume, release the lock upfront
  # so we skip a redundant doomed first attempt.
  if [[ "$MODE" == "resume" ]] && [[ "$QUIT_APP_ON_LOCK" == "1" ]]; then
    echo "==> [Codex Engineer] Closing Codex Desktop App gracefully before resuming..." >&2
    release_codex_app_lock
  fi

  while true; do
    exit_code=0
    CODEX_CHILD_PID=""
    if [[ "$USE_JSON_EVENTS" -eq 1 ]]; then
      if [[ "$VERBOSE" == "1" ]]; then
        "$@" < "$INPUT_FILE" 2>"$LOG_FILE" | tee "$EVENTS_FILE" || exit_code=${PIPESTATUS[0]}
        if [[ -s "$LOG_FILE" ]]; then
          cat "$LOG_FILE" >&2
        fi
      else
        "$@" < "$INPUT_FILE" >"$EVENTS_FILE" 2>"$LOG_FILE" &
        CODEX_CHILD_PID=$!
        wait "$CODEX_CHILD_PID" || exit_code=$?
        CODEX_CHILD_PID=""
      fi
    else
      if [[ "$VERBOSE" == "1" ]]; then
        "$@" < "$INPUT_FILE" 2>&1 | tee "$LOG_FILE" || exit_code=${PIPESTATUS[0]}
      else
        "$@" < "$INPUT_FILE" >"$LOG_FILE" 2>&1 &
        CODEX_CHILD_PID=$!
        wait "$CODEX_CHILD_PID" || exit_code=$?
        CODEX_CHILD_PID=""
      fi
    fi

    if [[ "$exit_code" -ne 0 ]] && [[ "$MODE" == "resume" ]] && [[ "$attempt" -eq 1 ]]; then
      if grep -qi "already has an active writer" "$LOG_FILE" "$EVENTS_FILE" 2>/dev/null; then
        if [[ "$QUIT_APP_ON_LOCK" == "1" ]]; then
          echo "==> [Codex Engineer] Thread still locked ('already has an active writer'). Waiting briefly and retrying resume..." >&2
          release_codex_app_lock
          attempt=2
          continue
        elif [[ "$QUEUE_ON_LOCK" == "1" ]] && [[ -n "${SESSION_ID:-}" ]]; then
          local q_rc=0
          queue_and_wait_for_thread "$SESSION_ID" "$WORKSPACE_DIR" "$INPUT_FILE" "$OUTPUT_FILE" "$EVENTS_FILE" "$LOG_FILE" || q_rc=$?
          if [[ "$q_rc" -eq 0 ]]; then
            exit_code=0
            break
          elif [[ "$q_rc" -eq 124 ]] || [[ "$q_rc" -eq 130 ]]; then
            exit_code="$q_rc"
            break
          elif [[ "$q_rc" -eq 4 ]]; then
            echo "HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer') and 'codex queue' does not support --image attachments (refused to silently drop image(s)). Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (--quit-app-on-lock), or fall back to 'fork'." >&2
          else
            echo "HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer') and 'codex queue' was unavailable or failed. Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (--quit-app-on-lock), or fall back to 'fork'." >&2
          fi
        else
          echo "HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer'). Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (--quit-app-on-lock), or fall back to 'fork'." >&2
        fi
      fi
    fi
    break
  done
  end_ts="$(date +%s)"
  elapsed_s=$((end_ts - start_ts))

  # Capture authoritative Codex session ID using the matching parser for the active output mode
  local captured_sid=""
  if [[ "$USE_JSON_EVENTS" -eq 1 ]]; then
    captured_sid="$(extract_session_id_from_jsonl "$EVENTS_FILE" || true)"
  else
    captured_sid="$(extract_session_id_from_text "$LOG_FILE" || true)"
  fi
  if [[ "$MODE" == "fork" ]]; then
    if [[ -n "$captured_sid" ]] && [[ "$captured_sid" != "${FORK_SOURCE_SESSION_ID:-}" ]]; then
      printf '%s\n' "$captured_sid" > "$SESSION_FILE"
    else
      rm -f "$SESSION_FILE"
    fi
  elif [[ -n "$captured_sid" ]]; then
    printf '%s\n' "$captured_sid" > "$SESSION_FILE"
  fi

  # Refresh embedded live model & project catalog asynchronously only when mtimes changed
  sync_options_async_if_needed

  if [[ "$exit_code" -ne 0 ]]; then
    echo "" >&2
    echo "ERROR: codex exited with code $exit_code (after ${elapsed_s}s)." >&2
    if [[ "$VERBOSE" != "1" ]] && [[ -f "$LOG_FILE" ]] && [[ -s "$LOG_FILE" ]]; then
      echo "Full process log: $LOG_FILE" >&2
      echo "--- Last 60 lines of log ---" >&2
      tail -n 60 "$LOG_FILE" >&2 || true
      echo "----------------------------" >&2
    elif [[ "$VERBOSE" != "1" ]] && [[ -f "$EVENTS_FILE" ]] && [[ -s "$EVENTS_FILE" ]]; then
      echo "Event stream log: $EVENTS_FILE" >&2
      echo "--- Last 30 lines of events ---" >&2
      tail -n 30 "$EVENTS_FILE" >&2 || true
      echo "-------------------------------" >&2
    fi
    echo "Hint: If this is an authentication error, run 'codex login' in your terminal once to sign in." >&2
    RUN_FINALIZED="1"
    trap - INT TERM HUP
    write_console_status "error" "${captured_sid:-${SESSION_ID:-}}" "$start_ts" "$elapsed_s" "$exit_code" "" "" ""
    exit "$exit_code"
  fi

  if [[ "$MODE" == "fork" ]]; then
    if [[ -z "$captured_sid" ]] || [[ "$captured_sid" == "${FORK_SOURCE_SESSION_ID:-}" ]]; then
      echo "ERROR: fork completed without a distinct new session ID (source: '${FORK_SOURCE_SESSION_ID:-unknown}'). Cleared stale session file to prevent accidentally resuming the source thread." >&2
      RUN_FINALIZED="1"
      trap - INT TERM HUP
      write_console_status "error" "" "$start_ts" "$elapsed_s" "1" "" "" ""
      exit 1
    fi
  fi

  if [[ -n "$captured_sid" ]]; then
    echo "==> [Codex Engineer] Session ID: $captured_sid (saved to $SESSION_FILE)"
  fi

  local usage_summary=""
  if [[ "$USE_JSON_EVENTS" -eq 1 ]]; then
    usage_summary="$(extract_usage_from_jsonl "$EVENTS_FILE" || true)"
  fi
  if [[ -n "$usage_summary" ]]; then
    echo "==> [Codex Engineer] Telemetry: duration=${elapsed_s}s | ${usage_summary}"
  else
    echo "==> [Codex Engineer] Telemetry: duration=${elapsed_s}s"
  fi

  local git_status_out="" git_diff_stat="" git_diff_head=""
  if [[ "$IS_GIT_REPO" -eq 1 ]] && [[ "$MODE" != "review" ]]; then
    git_status_out="$(git status --short 2>/dev/null | head -n 40 || true)"
    if [[ -n "$git_status_out" ]]; then
      git_diff_stat="$(git diff --stat 2>/dev/null | head -n 40 || true)"
      if [[ "$VERBOSE" != "1" ]]; then
        git_diff_head="$(git diff HEAD 2>/dev/null || true)"
      fi
    fi
  fi
  RUN_FINALIZED="1"
  trap - INT TERM HUP
  write_console_status "done" "${captured_sid:-${SESSION_ID:-}}" "$start_ts" "$elapsed_s" "0" "$usage_summary" "$git_status_out" "$git_diff_stat"

  if [[ "$VERBOSE" != "1" ]]; then
    if [[ "$USE_JSON_EVENTS" -eq 1 ]]; then
      echo "==> [Codex Engineer] Completed cleanly. Events: $EVENTS_FILE | Full process log: $LOG_FILE"
    else
      echo "==> [Codex Engineer] Completed cleanly. Full process log: $LOG_FILE"
    fi
    if [[ -s "$OUTPUT_FILE" ]]; then
      echo ""
      echo "=== Codex Final Summary ==="
      cat "$OUTPUT_FILE"
    fi
    if [[ "$IS_GIT_REPO" -eq 1 ]] && [[ "$MODE" != "review" ]]; then
      if [[ "$USE_WORKTREE" == "1" ]]; then
        echo "==> [Codex Engineer] Note: --worktree was enabled; verify changes inside the created worktree (Git summary below reflects the original workspace checkout)."
      fi
      if [[ -n "$git_status_out" ]]; then
        echo ""
        echo "=== Git Workspace Changes ==="
        printf '%s\n' "$git_status_out"
        if [[ -n "$git_diff_stat" ]]; then
          echo "--- git diff --stat ---"
          printf '%s\n' "$git_diff_stat"
        fi
        if [[ -n "$git_diff_head" ]]; then
          local diff_lines
          diff_lines="$(printf '%s\n' "$git_diff_head" | wc -l | tr -d ' ')"
          echo "--- git diff HEAD (inline preview) ---"
          if [[ "$diff_lines" -le 120 ]]; then
            printf '%s\n' "$git_diff_head"
          else
            printf '%s\n' "$git_diff_head" | head -n 120
            echo "... (diff truncated at 120 of ${diff_lines} lines; inspect specific files only if needed)"
          fi
        fi
      fi
    fi
  fi
}

if [[ ${#OVERRIDE_DESC[@]} -gt 0 ]]; then
  echo "==> [Codex Engineer] Runtime config: ${OVERRIDE_DESC[*]}"
else
  echo "==> [Codex Engineer] Runtime config: using ~/.codex/config.toml defaults"
fi

case "$MODE" in
  execute)
    # Reset stale artifacts so a new task can never inherit an older run's summary or session ID
    rm -f "$OUTPUT_FILE" "$SESSION_FILE" "$EVENTS_FILE"
    PROMPT_HEADER="You are the Principal Software Engineer in a Google Antigravity + OpenAI Codex workflow. <stdin> contains the user-approved specification defining the goal, UX/business behavior, edge cases, scope boundaries, and acceptance criteria inside $(pwd). You own the 'How': inspect the relevant code, design clean and idiomatic engineering implementations matching existing codebase conventions, and strictly respect scope boundaries. Keep command outputs concise: never dump full large files or raw multi-hundred-line logs to stdout; prefer targeted line ranges or summarized checks. Do not run git commit, git push, git reset --hard, or git checkout -- unless explicitly requested. Before finishing, run the relevant build, typecheck, lint, and test commands yourself inside the workspace and fix any failures on the spot so you deliver working, verified code in one pass. End with a concise technical summary of files changed and verification commands executed."
    echo "==> [Codex Engineer] Starting implementation & self-test in: $WORKSPACE_DIR"
    echo "==> [Codex Engineer] Spec file: $INPUT_FILE"
    run_codex_cmd codex exec \
      "${APPROVAL_FLAGS[@]}" \
      --color never \
      ${JSON_FLAGS[@]+"${JSON_FLAGS[@]}"} \
      ${ISOLATE_FLAGS[@]+"${ISOLATE_FLAGS[@]}"} \
      ${WORKTREE_FLAGS[@]+"${WORKTREE_FLAGS[@]}"} \
      ${SCHEMA_FLAGS[@]+"${SCHEMA_FLAGS[@]}"} \
      ${IMAGE_FLAGS[@]+"${IMAGE_FLAGS[@]}"} \
      ${OVERRIDE_FLAGS[@]+"${OVERRIDE_FLAGS[@]}"} \
      ${GIT_FLAGS[@]+"${GIT_FLAGS[@]}"} \
      ${OUT_FLAGS[@]+"${OUT_FLAGS[@]}"} \
      "$PROMPT_HEADER"
    ;;

  review)
    # OUTPUT_FILE existence was already checked fail-closed before entering WORKSPACE_DIR,
    # and LOG_FILE / EVENTS_FILE / SESSION_FILE live in an isolated plugin temp directory.
    if [[ "$ADVERSARIAL" == "1" ]]; then
      PROMPT_HEADER="You are a Red-Team Adversarial Code & Design Auditor in a Google Antigravity + OpenAI Codex workflow. You are running in strict read-only mode inside $(pwd) — do not modify any files. Do NOT praise the code; actively try to break it. Hunt for flawed assumptions, edge-case crashes, race conditions, locking/state bugs, security/permission boundary gaps, and silent failure modes.${BASE_DIFF_CONTEXT} Inspect files or diffs concisely (never dump full large files to stdout) and report concrete findings grouped by severity (P0 Critical / P1 High / P2 Medium / P3 Low) with exact file:line references, minimal reproduction paths, and direct fixes."
      echo "==> [Codex Reviewer] Starting adversarial read-only audit in: $WORKSPACE_DIR"
    else
      PROMPT_HEADER="You are a Principal Code Reviewer & Architecture Auditor in a Google Antigravity + OpenAI Codex workflow. You are running in strict read-only mode inside $(pwd) — do not attempt to modify any files.${BASE_DIFF_CONTEXT} Read the audit scope in <stdin>, inspect the relevant source files or git diff concisely (never dump full large files to stdout), and report concrete findings grouped by severity (Critical / Warning / Suggestion) with exact file:line references and actionable recommendations."
      echo "==> [Codex Reviewer] Starting read-only audit in: $WORKSPACE_DIR"
    fi
    echo "==> [Codex Reviewer] Audit spec: $INPUT_FILE"
    run_codex_cmd codex exec \
      "${APPROVAL_FLAGS[@]}" \
      --color never \
      ${JSON_FLAGS[@]+"${JSON_FLAGS[@]}"} \
      ${ISOLATE_FLAGS[@]+"${ISOLATE_FLAGS[@]}"} \
      ${SCHEMA_FLAGS[@]+"${SCHEMA_FLAGS[@]}"} \
      ${IMAGE_FLAGS[@]+"${IMAGE_FLAGS[@]}"} \
      ${OVERRIDE_FLAGS[@]+"${OVERRIDE_FLAGS[@]}"} \
      ${GIT_FLAGS[@]+"${GIT_FLAGS[@]}"} \
      ${OUT_FLAGS[@]+"${OUT_FLAGS[@]}"} \
      "$PROMPT_HEADER"
    ;;

  resume)
    # Explicit option validation & precedence BEFORE touching any existing summary file:
    # 1) --session and --last are mutually exclusive
    # 2) Explicit --session <id>
    # 3) Explicit --last (overrides any existing .session_id file)
    # 4) Auto-read pinned .session_id file
    # 5) Fail closed
    if [[ -n "$SESSION_ID" ]] && [[ "$ALLOW_LAST" == "1" ]]; then
      echo "ERROR: --session and --last are mutually exclusive." >&2
      exit 2
    fi

    RESUME_MODE=""
    if [[ -n "$SESSION_ID" ]]; then
      RESUME_MODE="pinned"
    elif [[ "$ALLOW_LAST" == "1" ]]; then
      RESUME_MODE="last"
    elif [[ -f "$SESSION_FILE" ]]; then
      SESSION_ID="$(head -n 1 "$SESSION_FILE" | tr -d '[:space:]' || true)"
      if [[ -n "$SESSION_ID" ]]; then
        RESUME_MODE="pinned"
      fi
    fi

    if [[ -z "$RESUME_MODE" ]]; then
      echo "ERROR: No pinned session ID found for resume (checked --session and ${SESSION_FILE}). Pass --session <id> or --last explicitly." >&2
      exit 2
    fi

    # Only reset stale summary/events AFTER resume target is validated
    rm -f "$OUTPUT_FILE" "$EVENTS_FILE"
    echo "==> [Codex Engineer] Follow-up review feedback: $INPUT_FILE"
    if [[ "$RESUME_MODE" == "pinned" ]]; then
      echo "==> [Codex Engineer] Resuming pinned Codex session '${SESSION_ID}' in: $WORKSPACE_DIR"
      run_codex_cmd codex exec \
        "${APPROVAL_FLAGS[@]}" \
        --color never \
        resume \
        ${JSON_FLAGS[@]+"${JSON_FLAGS[@]}"} \
        ${ISOLATE_FLAGS[@]+"${ISOLATE_FLAGS[@]}"} \
        ${IMAGE_FLAGS[@]+"${IMAGE_FLAGS[@]}"} \
        ${OVERRIDE_FLAGS[@]+"${OVERRIDE_FLAGS[@]}"} \
        ${GIT_FLAGS[@]+"${GIT_FLAGS[@]}"} \
        ${OUT_FLAGS[@]+"${OUT_FLAGS[@]}"} \
        "$SESSION_ID" \
        -
    else
      echo "==> [Codex Engineer] Explicitly resuming latest Codex session (--last) in: $WORKSPACE_DIR"
      run_codex_cmd codex exec \
        "${APPROVAL_FLAGS[@]}" \
        --color never \
        resume \
        --last \
        ${JSON_FLAGS[@]+"${JSON_FLAGS[@]}"} \
        ${ISOLATE_FLAGS[@]+"${ISOLATE_FLAGS[@]}"} \
        ${IMAGE_FLAGS[@]+"${IMAGE_FLAGS[@]}"} \
        ${OVERRIDE_FLAGS[@]+"${OVERRIDE_FLAGS[@]}"} \
        ${GIT_FLAGS[@]+"${GIT_FLAGS[@]}"} \
        ${OUT_FLAGS[@]+"${OUT_FLAGS[@]}"} \
        -
    fi
    ;;

  fork)
    if [[ -z "$SESSION_ID" ]] && [[ -f "$SESSION_FILE" ]]; then
      SESSION_ID="$(head -n 1 "$SESSION_FILE" | tr -d '[:space:]' || true)"
    fi
    if [[ -z "$SESSION_ID" ]]; then
      echo "ERROR: fork requires a source session ID (pass --session <id> or provide an output path with an existing .session_id file)." >&2
      exit 2
    fi
    FORK_SOURCE_SESSION_ID="$SESSION_ID"
    # Clear stale summary, events, AND source .session_id AFTER reading source ID so a failed/unidentified fork never leaves a pointer back to the source thread
    rm -f "$OUTPUT_FILE" "$EVENTS_FILE" "$SESSION_FILE"
    echo "==> [Codex Engineer] Forking Codex session '${FORK_SOURCE_SESSION_ID}' in: $WORKSPACE_DIR"
    echo "==> [Codex Engineer] Fork prompt file: $INPUT_FILE"
    run_codex_cmd codex exec \
      "${APPROVAL_FLAGS[@]}" \
      --color never \
      fork \
      ${JSON_FLAGS[@]+"${JSON_FLAGS[@]}"} \
      ${ISOLATE_FLAGS[@]+"${ISOLATE_FLAGS[@]}"} \
      ${IMAGE_FLAGS[@]+"${IMAGE_FLAGS[@]}"} \
      ${OVERRIDE_FLAGS[@]+"${OVERRIDE_FLAGS[@]}"} \
      ${GIT_FLAGS[@]+"${GIT_FLAGS[@]}"} \
      ${OUT_FLAGS[@]+"${OUT_FLAGS[@]}"} \
      "$FORK_SOURCE_SESSION_ID" \
      -
    ;;

  *)
    echo "ERROR: Unknown subcommand '$MODE' (expected 'doctor', 'list-options', 'sync-options', 'list-projects', 'init-shared', 'list-sessions', 'show-session', 'cleanup-worktree', 'execute', 'review', 'resume', or 'fork')." >&2
    usage
    ;;
esac
