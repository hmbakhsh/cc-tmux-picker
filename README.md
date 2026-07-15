# cc-tmux-picker

A fast **fzf popup that lists every live [Claude Code](https://docs.claude.com/en/docs/claude-code/overview) session running across your tmux windows and panes**, and jumps you straight to the one you pick.

Built for the "one tmux session, many Claude Code windows" workflow: when you have 15 agents going at once, the tmux status bar overflows and the tabs stop telling you anything useful. This gives you a single sortable, searchable list instead.

```
● working    7s  Opus 4.8    120k   ·    pulse_new                     docs/hermes-vm-findings          12.1
● idle       9m  Opus 4.8    278k  ⑂ wt  concept-history-llm-passes    fix/llm-usage-run-scoping        9.2
● idle      27m  Fable 5     365k  ⑂ wt  internal-ui-cleanup-refactor  feat/internal-ui-cleanup-refactor 2.1
● idle      48m  Opus 4.8     79k   ·    pulse_new                     feat/hermes-skill                11.1
```

Each row is one Claude Code session:

| Column | Meaning |
|---|---|
| `●` | Status — 🟢 `idle` (your turn / done) · 🔴 `working` (busy) |
| age | Time since last activity (transcript mtime). **Rows sort most-recent-first.** |
| model | Model in use (`Opus 4.8`, `Fable 5`, …) |
| ctx | Last-turn token usage — a rough "how heavy" heuristic, not exact live context |
| `⑂ wt` / `·` | Whether the session runs in a **git worktree** (`⑂ wt`) or the main checkout (`·`) |
| window | tmux window name |
| branch | Actual git branch (often differs from the window name) |
| loc | `window.pane` jump target |

**Keys:** `enter` jump to that session · `ctrl-o` toggle a live preview of the pane · type to fuzzy-filter.

## How it works

- `claude agents --json` is the source of truth for which sessions exist and their status.
- Each agent PID is walked up its parent chain until it hits a tmux `pane_pid`, giving the exact `window.pane` — so it works even when many agents live in one tmux session.
- Model / context / branch are read from the session transcript (`~/.claude/projects/**/*.jsonl`, tail read only, so it stays fast).
- Jumping uses `tmux switch-client` (no nested tmux-in-tmux).

No tmux plugin required — it's a single script.

## Requirements

| Tool | Why | Install |
|---|---|---|
| **tmux** ≥ 3.2 | `display-popup` host | [tmux install guide](https://github.com/tmux/tmux/wiki/Installing) · `brew install tmux` |
| **fzf** ≥ 0.65 | the picker UI (`--footer`/border features) | [fzf install](https://github.com/junegunn/fzf#installation) · `brew install fzf` |
| **python3** ≥ 3.8 | row rendering / pid mapping | preinstalled on macOS; `brew install python` |
| **Claude Code** | provides `claude agents --json` | [install Claude Code](https://docs.claude.com/en/docs/claude-code/setup) |

## Install

```bash
# 1. Grab the script
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/hmbakhsh/cc-tmux-picker/main/cc-tmux-picker.sh \
  -o ~/.local/bin/cc-tmux-picker.sh
chmod +x ~/.local/bin/cc-tmux-picker.sh
```

Or clone and symlink:

```bash
git clone https://github.com/hmbakhsh/cc-tmux-picker.git
ln -s "$PWD/cc-tmux-picker/cc-tmux-picker.sh" ~/.local/bin/cc-tmux-picker.sh
```

Then bind it in `~/.tmux.conf` (opens as a borderless popup so fzf draws its own frame):

```tmux
bind u display-popup -B -w '90%' -h '90%' -E '~/.local/bin/cc-tmux-picker.sh'
```

Reload tmux:

```bash
tmux source-file ~/.tmux.conf
```

Now hit **`prefix` + `u`** inside tmux.

## Configuration

All knobs live at the bottom of the script (the `fzf` invocation) and in `~/.tmux.conf`:

- **Popup size** — change `-w`/`-h` on the `display-popup` bind.
- **Border color** — `--color='border:#89b4fa,...'` (default is Catppuccin blue).
- **Preview default** — remove `hidden` from `--preview-window` to show it by default.
- **Keybind** — swap `bind u` for any key.

## Notes / limitations

- Status is only `idle` / `working` (from `claude agents --json`). A session paused on a permission prompt shows `idle`, not a distinct "waiting for you" state.
- `ctx` counts the last turn's input + cache tokens across cache tiers, so it can read above the model's context window — treat it as a relative weight, not an exact percentage.
- Tested on macOS. On Linux the `ps -o ppid=` parent-walk works the same; if `python3` isn't on PATH, adjust the shebang/interpreter call.

## License

MIT — see [LICENSE](LICENSE).
