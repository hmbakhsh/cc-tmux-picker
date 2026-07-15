#!/usr/bin/env bash
# fzf picker over live Claude Code sessions, mapped to their tmux window/pane.
# Fits a one-session/many-windows layout: `claude agents --json` is the source of
# truth; each agent pid is climbed up its parent chain until it hits a tmux
# pane_pid, giving the exact window.pane to jump to. Rows carry a last-activity
# age (transcript mtime) and sort most-recent-first.
#
#   cc-tmux-picker.sh          fzf picker; enter jumps the client to the pane.
#   cc-tmux-picker.sh --list   print rows only (used by fzf reload after kill).
set -uo pipefail

emit_rows() {
  local panes agents
  panes="$(tmux list-panes -a -F '#{pane_pid}	#{session_name}:#{window_index}.#{pane_index}	#{window_name}' 2>/dev/null)"
  agents="$(claude agents --json 2>/dev/null)"
  [ -z "$agents" ] && return 0
  PANES="$panes" python3 - "$agents" <<'PY'
import glob, json, os, subprocess, sys, time

agents = json.loads(sys.argv[1])
now = time.time()
home = os.path.expanduser("~")

# pane_pid -> "session:window.pane"  and its window name
pane_by_pid, wname_by_target = {}, {}
for line in os.environ.get("PANES", "").splitlines():
    pid, target, wname = (line.split("\t") + ["", "", ""])[:3]
    if pid:
        pane_by_pid[pid] = target
        wname_by_target[target] = wname

_ppid_cache = {}
def ppid(pid):
    if pid not in _ppid_cache:
        out = subprocess.run(["ps", "-o", "ppid=", "-p", str(pid)],
                             capture_output=True, text=True).stdout.strip()
        _ppid_cache[pid] = out or "0"
    return _ppid_cache[pid]

def find_target(pid):
    cur, hops = str(pid), 0
    while cur and cur not in ("0", "1") and hops < 40:
        if cur in pane_by_pid:
            return pane_by_pid[cur]
        cur = ppid(cur); hops += 1
    return ""

MODEL_SHORT = {
    "opus": "Opus", "sonnet": "Sonnet", "haiku": "Haiku", "fable": "Fable",
}
def short_model(m):
    if not m:
        return "?"
    m = m.replace("claude-", "")
    for key, name in MODEL_SHORT.items():
        if key in m:
            ver = "".join(c for c in m.split(key, 1)[1] if c.isdigit() or c == ".").strip(".-")
            ver = ".".join(ver[:2]) if len(ver) == 2 else ver  # 48 -> 4.8
            return f"{name}{(' ' + ver) if ver else ''}"
    return m[:8]

_wt_cache = {}
def is_worktree(cwd):
    """True if cwd is a linked git worktree (not the main checkout)."""
    if not cwd:
        return False
    if cwd not in _wt_cache:
        r = subprocess.run(["git", "-C", cwd, "rev-parse", "--git-dir", "--git-common-dir"],
                           capture_output=True, text=True)
        out = r.stdout.split()
        if len(out) == 2:
            # git-dir differs from git-common-dir only inside a linked worktree
            val = os.path.realpath(os.path.join(cwd, out[0])) \
               != os.path.realpath(os.path.join(cwd, out[1]))
        else:
            # git unavailable (e.g. worktree removed under a live session) -> path heuristic
            val = "/.worktrees/" in cwd
        _wt_cache[cwd] = val
    return _wt_cache[cwd]

def meta_of(session_id):
    """(age_sec, model, ctx_tokens, branch) from the newest transcript for this session."""
    hits = glob.glob(os.path.join(home, ".claude", "projects", "*", f"{session_id}.jsonl"))
    if not hits:
        return None, None, None, None
    path = max(hits, key=os.path.getmtime)
    age = now - os.path.getmtime(path)
    model = ctx = branch = None
    try:
        with open(path, "rb") as fh:
            fh.seek(0, 2)
            fh.seek(max(0, fh.tell() - 65536))         # tail read: model recurs per msg
            tail = fh.read().decode("utf-8", "ignore").splitlines()
        for line in tail:                              # walk forward; keep last seen
            try: d = json.loads(line)
            except Exception: continue
            if d.get("gitBranch"): branch = d["gitBranch"]
            msg = d.get("message", {})
            if isinstance(msg, dict):
                if msg.get("model"): model = msg["model"]
                u = msg.get("usage")
                if isinstance(u, dict):
                    ctx = (u.get("input_tokens", 0) + u.get("cache_read_input_tokens", 0)
                           + u.get("cache_creation_input_tokens", 0))
    except Exception:
        pass
    return age, model, ctx, branch

def fmt_age(sec):
    if sec is None:
        return "  -"
    sec = int(sec)
    if sec < 60:   return f"{sec}s"
    if sec < 3600: return f"{sec // 60}m"
    if sec < 86400:return f"{sec // 3600}h"
    return f"{sec // 86400}d"

def fmt_ctx(n):
    if not n:
        return "  -"
    return f"{n // 1000}k" if n >= 1000 else str(n)

GREY, RESET = "\033[90m", "\033[0m"
DOT = {"busy": "\033[31m●", "idle": "\033[32m●"}   # colored bullet only

def pad(text, width):
    if len(text) > width:
        return text[:width - 1] + "…"
    return text.ljust(width)

rows = []
for a in agents:
    target = find_target(a.get("pid"))
    if not target:
        continue
    status = a.get("status", "")
    dot = DOT.get(status, "\033[90m●")
    label = {"busy": "working", "idle": "idle"}.get(status, "?")
    sec, model, ctx, branch = meta_of(a.get("sessionId", ""))
    wname = wname_by_target.get(target, "").lstrip("*! ").strip()
    loc = target.split(":", 1)[1] if ":" in target else target  # window.pane
    wt = "\033[33m⑂ wt\033[0m" if is_worktree(a.get("cwd", "")) else "\033[90m ·  \033[0m"
    # fixed-width, ansi-free padding so columns line up; color re-applied per cell
    line = (f"{dot} {RESET}{pad(label, 7)}  "
            f"{GREY}{fmt_age(sec):>4}{RESET}  "
            f"{pad(short_model(model), 9)}  {GREY}{fmt_ctx(ctx):>5}{RESET}  "
            f"{wt}  {pad(wname, 30)}  {pad(branch or '-', 34)}  {GREY}{pad(loc, 7)}{RESET}")
    rows.append(((sec if sec is not None else 1e18), target, line))

for _, target, line in sorted(rows):
    # target \t display   (target hidden via --with-nth=2)
    print(f"{target}\t{line}")
PY
}

[ "${1:-}" = '--list' ] && { emit_rows; exit 0; }

if ! command -v fzf >/dev/null 2>&1; then
  tmux display-message "cc-tmux-picker: fzf required"; exit 0
fi

sel=$(emit_rows | fzf --ansi --delimiter='\t' --with-nth=2 \
  --reverse --cycle \
  --border=rounded --border-label=' Claude sessions ' --padding=0,1 \
  --color='border:#89b4fa,label:#89b4fa' \
  --preview='tmux capture-pane -ept {1}' --preview-window='right,40%,wrap,hidden' \
  --bind='ctrl-o:toggle-preview')

[ -z "$sel" ] && exit 0
target=$(printf '%s' "$sel" | cut -f1)
tmux switch-client -t "$target"
tmux select-pane -t "$target"
