# claude-remote

A thin shell wrapper that makes interactive [Claude Code](https://docs.anthropic.com/en/docs/claude-code) sessions remotely attachable from another device — tested with an iPad running [Blink Shell](https://blink.sh) over the local network.

See the full design rationale: [docs/specs/2026-06-15-claude-remote-design.md](docs/specs/2026-06-15-claude-remote-design.md)

---

## What it does

`claude-remote` launches Claude Code inside a named tmux session so that any SSH client on the same network can attach, detach, and resume the session without interrupting it. Its picker (`claude-remote --pick`, also installed as `claude-remote-pick`) lists all running Claude sessions (enriched with project name, status, context %, and model via `abtop`) and lets you attach to one — locally or over SSH.

The only code we own is one stateless shell script, a library, and the anchor app (`anchor-app/` — a tiny C stub + `Info.plist`). Everything else is handled by existing infrastructure:

| Concern | Tool | Role |
|---|---|---|
| Session persistence & attach/detach | **tmux** | Keeps Claude alive; transports the terminal |
| Remote transport & authentication | **sshd** | Carries the SSH connection; enforces key auth |
| Session metadata (status, context, model) | **abtop** | Reads Claude's state file and exposes it as JSON |
| Picker UI (optional) | **fzf** | Fuzzy session selection when present; falls back to a numbered menu |
| Own code | `bin/claude-remote` (`bin/claude-remote-pick` is a second name for it) | Stateless glue script |

No long-running daemon of our own. We start nothing that does not already exist.

---

## Requirements

**Runtime:**

- [tmux](https://github.com/tmux/tmux) `>= 3.2` (for `display-message -d` in the Ctrl+Z binding; everything else works from 3.0)
- [jq](https://jqlang.github.io/jq/)
- abtop (Claude Code session metadata; the picker falls back gracefully if unavailable)

**Optional:**

- [fzf](https://github.com/junegunn/fzf) — when installed and the picker runs on a terminal, it is used for fuzzy session selection; otherwise the picker falls back to a plain numbered menu

**Development only:**

- [bats-core](https://github.com/bats-core/bats-core) — test runner
- [shellcheck](https://www.shellcheck.net/) — shell linter
- [shfmt](https://github.com/mvdan/sh) — shell formatter

---

## Install

```bash
git clone <this-repo> ~/tools/claude-remote
cd ~/tools/claude-remote
./install.sh
```

`install.sh` is **idempotent**: it can be run again after pulling updates without side-effects.

What it does:

1. Creates `~/.local/bin/` if missing.
2. Symlinks `bin/claude-remote` and `bin/claude-remote-pick` into `~/.local/bin/`, and builds + installs `ClaudeRemoteAnchor.app` into `~/Applications/`.
3. Appends five tmux options to `~/.tmux.conf` if not already present:
   - `setw -g aggressive-resize on` and `set -g window-size latest` — size the window to the most recently active client, so the Mac is not permanently shrunk to a smaller iPad screen while both are attached (it resizes back as soon as the Mac is active again).
   - `set -g focus-events on` — forwards the terminal's focus in/out events to Claude Code, which silences its startup warning about missing focus events when it runs inside tmux.
   - `bind-key S set-option status` — `Prefix+S` toggles the status line. `claude-remote` hides the status line per session (Claude's full-screen TUI uses the whole height); this lets you bring it back to glance at the session name or clock.
   - `bind -n C-z …` — swallows **Ctrl+Z in Claude panes**. Claude runs as the pane process itself, with no shell in between, so a stray Ctrl+Z has no job-control parent to return from: `fg` is typed into nowhere, the TUI stops responding, and the session is only recoverable by restarting it (`claude-remote -- --resume`). Claude cannot rebind the key itself (it consumes `0x1A` before its own key map), so tmux intercepts it one layer below. Conditional on `pane_current_command`, so Ctrl+Z stays ordinary job control in every other pane. Three things worth knowing:
     - **Your own C-z binding wins.** If the config already contains an active root-table `C-z` binding that is not ours (`bind` or `bind-key`, `-n` or `-T root`), the installer leaves it alone and says so — the Ctrl+Z protection is then *not* installed. A commented-out line or an `unbind -n C-z` does not count as a binding, so those do not block the install.
     - **A running tmux server does not pick it up.** tmux reads its config only when the server is born, and this setup keeps one server alive for weeks (see the anchor below). The installer points this out; `tmux source-file ~/.tmux.conf` applies it without losing sessions.
     - **Only a native `claude` binary is covered.** tmux resolves `pane_current_command` from the process image, so a `#!` wrapper — an npm/node install, a version-manager shim — reports `node` and the binding does not match it.
4. Installs a per-user `LaunchAgent` (`~/Library/LaunchAgents/de.valgard.claude-remote-anchor.plist`, loaded only in the GUI/`Aqua` session). At login **and every `CR_ANCHOR_INTERVAL` seconds** (default 60) it launches `~/Applications/ClaudeRemoteAnchor.app` via `open`. The app's stub execs `claude-remote-pick --supervise-anchor`, which starts a hidden tmux holding session **only when no tmux server is running** — otherwise it does nothing — and then stays alive as a supervisor. This keeps the tmux server anchored in a Keychain-capable (`Aqua`) launchd domain. Without it, the **first** session started over SSH from the iPad would birth the server in the `Background` domain, where Claude Code's login-Keychain write (OAuth token refresh) fails with `errSecInteractionNotAllowed (-25308)`. The periodic launch is self-healing (re-establishes an `Aqua` server within one interval if it ever dies) and makes the agent safe to load at any time: with sessions already running it no-ops, then takes over automatically once they end — no reboot needed. Only meaningful while you are logged into the Mac's GUI (the Keychain is unreachable otherwise anyway).
5. Prints setup instructions (see below).

Make sure `~/.local/bin` is in your `PATH`.

---

## Setup

After running the installer, follow the printed instructions:

### 1 — Wrap your `claude` shell function

Add this to your shell config (`~/.zshrc`, `~/.bashrc`, …):

```zsh
claude() {
  local git_root=$(git rev-parse --show-toplevel 2>/dev/null)
  if [[ -n "$git_root" ]]; then
    (cd "$git_root" && claude-remote -- "$@")
  else
    claude-remote -- "$@"
  fi
}
```

This ensures every `claude` invocation on your Mac lands inside a named tmux session. Flags after `--` are forwarded verbatim to Claude Code.

### 2 — Restrict the iPad SSH key

Generate a dedicated key on the iPad (in Blink: `ssh-keygen -t ed25519`), then add it to `~/.ssh/authorized_keys` on the Mac as a single line:

```
command="/Users/you/.local/bin/claude-remote-pick",no-port-forwarding,no-X11-forwarding,no-agent-forwarding ssh-ed25519 AAAA... ipad
```

Replace the key fingerprint and the path with the actual values printed by `install.sh`.

### 3 — Connect from the iPad

In Blink, connect to `macbook.local` (Bonjour/mDNS, resolved automatically on the local network — home Wi-Fi or iPhone hotspot). No VPN needed for the core use case.

```
ssh macbook.local
```

The picker opens immediately; select a session to attach.

---

## Usage

### `claude-remote`

```
claude-remote [-l|--label LABEL] [--no-attach] [-- CLAUDE_ARGS...]
claude-remote --pick
claude-remote -a|--attach NAME
claude-remote --list
claude-remote --restart
claude-remote --save
claude-remote --restore [SNAPSHOT_FILE]
claude-remote -h|--help
```

Launches Claude Code in a fresh, named tmux session and attaches to it. The flags from `--pick` on do something else instead. Each of those comes first and stands alone apart from the `NAME` or `SNAPSHOT_FILE` shown (exit 2 otherwise; only `--help` ignores what follows it); after `--` it is an argument for `claude`.

| Flag | Description |
|---|---|
| `-l LABEL` / `--label LABEL` | Session name prefix. Defaults to the basename of `$PWD`. |
| `--no-attach` | Create the session but do not attach (prints the session name). |
| `-h` / `--help` | Print a short summary of the flags, the menu keys and the exit statuses on stdout (`claude-remote --help \| less` pages it) and exit 0, starting nothing. |
| `--` | Everything after this is forwarded to `claude` as-is. |
| `--pick` | Open the [picker](#the-picker). |
| `-a NAME` / `--attach NAME` | Attach straight to a running session (see [Attaching by name](#attaching-by-name)). |
| `--list` | Print the menu non-interactively, one `session<TAB>display` line per attachable session, and start nothing. Useful for scripting or debugging. Notes — the Claude sessions running outside claude-remote, that `abtop` is unavailable, or that the anchor is missing — go to stderr (not stdout). The exit status of a listing is always 0, so an empty list does not tell "no sessions" apart from "tmux could not be queried". |
| `--restart` | Restart the tmux server and restore every restorable session, as the picker's `Ctrl-T` does; it names the others before asking (see [Restarting the server](#restarting-the-server)). |
| `--save` | Save every session for a later `--restore` and stop nothing, e.g. before restarting the Mac (see [Keeping sessions across a Mac restart](#keeping-sessions-across-a-mac-restart)). |
| `--restore [SNAPSHOT_FILE]` | Bring the saved sessions back, or those of a restart snapshot. |

The session is named `<label>-<claude-pid>`. Each launch always starts a **new** session — use the picker to re-attach to an existing one.

The session starts in the current directory. If that directory was deleted or replaced while your shell sat in it (the prompt still shows its path), `claude-remote` starts nothing and says why, with the `cd` back in when a directory of that name exists again. Otherwise tmux would quietly start the session in your home folder.

**Example:**

```bash
# In a project directory:
claude-remote -l myproject -- --verbose
# → starts tmux session "myproject-<pid>", attaches immediately
```

### `claude-remote-pick`

The same program under a second name, the one the iPad's SSH key runs. Without arguments it opens the picker, as `claude-remote --pick` does. It also takes `--help` and every other flag of `claude-remote` except `-l` and `--no-attach`. Those two, and anything meant for `claude`, are refused with exit 2 and a message.

### The picker

Lists running Claude sessions and lets you attach to one.

If `fzf` is installed and the picker runs on a terminal, sessions are chosen via fuzzy search (Enter attaches and does nothing while the search matches no entry, `Ctrl-X` ends the highlighted session, `Ctrl-R` refreshes the list, `Ctrl-T` restarts the tmux server, `ESC` quits); otherwise, or when `fzf` fails, a numbered menu is shown (select a number to attach, `k<n>` ends session `n`, `r` refreshes, `s` restarts the tmux server, `q` quits). Ending a session asks for confirmation first (`beenden? [j/N]`, default No) and then runs `tmux kill-session` on it. Either way, a `＋ neue Session` entry starts a new session (prompts for a directory). At that prompt you can type a bare project name (no `/`, no leading `~`) and it resolves to a directory under `$CR_NEW_DIR` (default `~/Projects`) — so `myproject` means `~/Projects/myproject`, sparing you the awkward `~`/long-absolute-path typing on a remote keyboard; if it doesn't exist yet you're asked whether to create it (`Anlegen? [j/N]`). An empty input uses `$CR_NEW_DIR` itself, and explicit paths (`~/…`, `$HOME/…`, `/abs`) are taken as typed. Refreshing re-queries `abtop`/`tmux` so newly started or exited sessions show up without leaving the picker.

When a session ends (you quit Claude, or it exits), the few lines Claude prints on its way out — e.g. the session id for `claude --resume` — are shown to you instead of a bare tmux `[exited]`. In the picker you press Enter to dismiss them and return to the menu, as after any message the menu would otherwise cover (a directory that does not exist, a session that could not be started); with the direct `claude-remote` wrapper, and after `--attach`, they simply remain in your scrollback.

#### Attaching by name

`claude-remote --attach <name>` (short `-a <name>`) attaches straight to the running session the picker shows as `<name>`, e.g. one you started on the iPad and now want to continue on the Mac: `claude-remote --attach ABC-123`. `<name>` is the name as the picker displays it, in full even where the list cuts it short, or the exact tmux session name (`Projects-28211`). Quote a name that contains spaces. An exact, case-sensitive match on exactly one session attaches; when you detach you are back at your shell prompt, not in the menu, and the exit status is tmux's (1 if it refused, e.g. when run inside a tmux session). Several sessions of that name, or only partial matches (a substring of the name or the tmux name, any case), open the picker on just those sessions instead, so a near miss never lands you in the wrong one; refresh (`Ctrl-R` / `r`) to see every session. If nothing matches, it says so and exits 1, lists any Claude sessions running outside claude-remote (it cannot reach those), and names `claude-remote -- --resume <name>` for a session that has ended, unless `<name>` is the title of one of those listed. Without `abtop` only the titles and session names tmux knows are searched, and a name that matches none opens the picker on every session. The iPad's forced command passes no arguments, so this is for a terminal on the Mac. An unquoted name with a space is refused: `claude-remote --attach meine session` exits 2 rather than look for `meine` alone.

#### Restarting the server

Use `Ctrl-T` (numbered menu: `s`) when a long-running tmux server has been locked out by macOS — typically `Operation not permitted` on network volumes inside sessions, while `command claude` in a plain terminal still works. A fresh anchor instance and a fresh server do not inherit the lock-out; the existing Local Network permission stays as it is.

From a Mac terminal, `claude-remote --restart` does the same without the menu: the same confirmation, the same restart. It exits 0 when every restorable session came back, 1 when you declined or no answer could be read (nothing was done), and 2 for every other ending (refused, no snapshot, a failed or incomplete restart), whose reason it prints. Interrupting it at the question (Ctrl-C, a dropped SSH connection) removes the snapshot it had taken. The forced command set up for the iPad key runs the picker without arguments, so there it is `Ctrl-T`.

After a confirmation (`[j/N]`, default No) the restart replaces the anchor app instance and the tmux server, then restores every Claude session with `--resume <id>` in its original start directory. Before the restart, the confirmation lists sessions that are mid-turn (their current turn will be lost), sessions that last worked in a different directory than their start directory (they restart in the start directory and may need to move back, e.g. into a git worktree), and sessions that cannot be restored, with the reason. A session started with a flag that restricts it (`--disallowedTools`, `--tools`, `--settings`, `--strict-mcp-config`, `--permission-prompt-tool`) is one of them: only an allowlist of flags is carried over, and restored without such a flag it would run with fewer restrictions than before. `--allowedTools` is not such a flag, since it only pre-approves tools: it is dropped and listed, and the restored session simply asks again. If sessions were started or ended, or became unrestorable, while you read it, the restart says so, shows the updated list and asks again. A server that holds no session at all is restarted too (the confirmation says `Keine Sessions – nur Anchor und tmux-Server werden neu gestartet.`), because replacing the anchor instance is the cure and a plain `tmux kill-server` is not: the old instance would start the server again in the same state. The confirmation and the report name each session as `<title> (<tmux name>)`, e.g. `gokeepasslib_issue (Projects-48497)`, or by its tmux name alone when it has no title. That title comes only from sources tied to that exact session (its own terminal title, else the transcript of its exact session id), never from `abtop`'s guess, so two sessions in the same directory cannot swap names.

Before anything is stopped, the restart checks that the anchor LaunchAgent is loaded (it is what starts the new server) and refuses otherwise, with nothing stopped. It then prints the snapshot file, the command that restores from it and the report file (`<snapshot>.report`), then one line per step (stopping, waiting for the new server, restoring). From then on until the report it ignores Ctrl-C and the hang-up signal of a dropped SSH connection, so the restore runs to its end.

After the restart, the report lists:

- how many sessions came back;
- failures with their reasons. A session whose old process was still running after the stop counts as a failure (`alter Prozess läuft noch`), because that process no longer belongs to any tmux server;
- sessions that could not be restored, with the reason (as in the confirmation), so every session of the old server is named;
- sessions that were already running (they are not started twice);
- restored sessions that last worked in another directory, with that directory (they now run in their start directory);
- launch arguments that were dropped: positional prompts, `--name`, `--mcp-config` and anything else off the allowlist. A launch-time `--resume`, `--session-id`, `--continue` or `--fork-session` is not listed, because the restore replaces it with the exact session id rather than dropping it.

The report is also saved to `<snapshot>.report`, so it survives a dropped SSH connection. If the run ends before the restore (the server cannot be stopped, or no new server comes up), that file says why, including a failed `launchctl kickstart` with its exit code. If the restore did not finish, the report names the snapshot file again; retry with `claude-remote-pick --restore <file>`. Sessions that are already running are skipped, so a retry never duplicates anything. The snapshot and the report are readable only by you (mode 0600). The restart refuses to run from inside a session of the server it would restart — use a normal terminal or the iPad instead. Started from inside another tmux server, it still restarts the claude-remote server, never that one.

#### Keeping sessions across a Mac restart

```bash
claude-remote --save      # before restarting the Mac
claude-remote --restore   # after logging in again
```

`--save` records every session as the restart does: its exact session id, start directory and launch arguments, and whether it can be restored. It stops nothing, and it works from inside a session too. The record goes to `~/.local/state/claude-remote/sessions.tsv` (`$XDG_STATE_HOME/claude-remote/` when that is set), readable only by you. To put it elsewhere, set `CR_SAVE_FILE` where both `--save` and `--restore` see it (e.g. `~/.zshenv`), not in one shell only. It prints how many sessions can be restored, the ones that are mid-turn (let them finish before you restart, or that turn is lost; the conversation itself is not), the ones that last worked in another directory (they come back in their start directory, e.g. outside the git worktree they had moved into), and the ones that cannot be restored, with the reason, e.g. a start directory that no longer exists. Claude sessions running outside claude-remote (a plain terminal tab) cannot be saved; `--save` lists them when `abtop` can see them. Sessions you start after the save are not in it, and a `/clear` afterwards gives that session a new id, so the restore brings back the conversation from before the `/clear`; save again right before the restart. Exit status: 0 saved, 1 not saved.

Each `--save` replaces the previous one, which it keeps as `sessions.tsv.prev` (and names). So a save you take by mistake, e.g. after the restart with only one new session running and before the restore, loses nothing: `claude-remote --restore ~/.local/state/claude-remote/sessions.tsv.prev` brings the fuller one back. A save without a single restorable session is refused and changes nothing.

`--restore` without a file first names when the save was taken, then restores like the restart does and prints the same report. Right after login it waits up to 90 seconds (`CR_ANCHOR_WAIT`) for the anchor to come up; if none comes, it names the `launchctl kickstart` that starts it. Do not start a session, or any tmux, before the anchor is up: it would create a tmux server outside the anchor, and the restore refuses to run there. It then names `claude-remote --restart` as the way out, which replaces that server through the anchor and brings back its restorable sessions (naming any others before it asks); run `--restore` again afterwards. If sessions could not be restored, the report names the command that retries. The save stays where it is, and a session whose conversation is already running is skipped, so a retry never runs the same conversation twice, and a `--restore` while the saved sessions still run (the restart was called off) only lists them as already running. A session that has moved on to another conversation since (`/clear`, `/resume`) is not recognised and gets its saved one back as an additional session. Exit status: 0 when every restorable session is back or already running, 1 otherwise. With a file, `--restore <file>` restores that snapshot instead, e.g. one a restart left behind; it waits for the anchor the same way. An empty file name (an unset variable in `--restore "$snap"`) is refused rather than taken for no file.

The display columns when `abtop` is available — a status glyph, a name with its
`#pid`, the context-window %, the shortened model, and the current task:

```
  ► Picker zeigt PID statt Session-Namen #40787  49% opus   Bash make test
  ◐ pixaki-adapter #56281                        93% sonnet waiting for input
  ► MSM offene Aufgaben #64023                   33% opus   Edit tests/test_x.py
  ○ core_keeper #9                                5% —      idle here
```

The name is the most specific one available: whatever the session currently calls
itself — the title you gave it with Claude's `/rename`, otherwise the one Claude Code
generated for it — and failing that, the project `abtop` reports. That project is a *live*
value, so a session working inside a git worktree shows the worktree rather than the
directory it was launched from. The title is read from the session's own terminal
title where possible, so a `/rename` shows up in the picker within a couple of
seconds. Two sessions in the same directory are told apart by
their title where there is one — otherwise they differ only in the `#pid`. A `-l` label is not shown here; it lives on in
the tmux session name, which stays the attach key and stands in brackets until the details are there. Names longer than 38 characters
are shortened with `…`, and the column adapts to the widest name on screen.

Claude sessions that run outside claude-remote cannot be attached. When `abtop` sees
any, they are listed as plain text under a heading of their own, not as entries to
choose: above the sessions with `fzf` (below them once the list is long), below them in
the numbered menu.

```
Ohne claude-remote (nicht attachbar):
  ○ api-rewrite #70211   34% opus   Terminal
  ► nightly-jobs #65188   0% —      SDK
```

The name is the session's title, or the project if it has none. The last column says
where the session comes from: `Terminal` for an interactive `claude` typed into a shell,
`SDK` for one that a program runs (the Agent SDK or `claude -p`), otherwise the origin as
Claude Code names it (e.g. `claude-desktop`), or `—` if unknown.

With `fzf`, a list that would take more than a third of the screen moves into a pane of
its own below the sessions, so it never hides the ones you can attach. Scroll it by half a
page with `Ctrl-F` and `Ctrl-B`, or line by line with `Shift-↓` and `Shift-↑`; moving in
the menu takes it back to the top.

If the anchor that `install.sh` set up is missing (see [Install](#install)), the picker says
so above the sessions, and `--list` on stderr: a session you start then may be unable to log
in to Claude or to reach your local network. The note also names what helps at that moment:

- While a tmux server runs, `Ctrl-T` in the menu (`s` in the numbered one) or
  `claude-remote --restart` brings the anchor back.
- Without one, e.g. after a Mac restart, it comes by itself within a minute of your login at
  the Mac. Start no session before that, since the anchor only comes while no server runs.
- If it cannot start at all, run `install.sh` again at the Mac.

A direct launch (`claude-remote`) shows the same note and then waits: Enter starts the session
anyway, `Ctrl-C` leaves it, because Claude's full screen would cover the note at once. It does
not wait with `--no-attach` or where nobody could answer.

Glyphs: `►` executing/thinking · `◐` waiting · `○` idle. On a terminal the glyph
and context-% are colour-coded (green/yellow/red); `--list` output stays plain for
scripting. Falls back to a plain list of the tmux sessions, each as `title (tmux name)`
without the other columns, if `abtop` is not
installed or produces no output, takes longer than 20 seconds (`CR_ABTOP_TIMEOUT`, `0` for
no limit), or reports no session although a pane runs `claude` (it does that when the `ps`
it relies on does not work); a note names the reason. `abtop` reads the transcripts of all
running sessions each time, so on a busy Mac that takes a few seconds.

With `fzf` 0.73 or newer the picker does not wait for it: it opens at once with the titles
tmux knows, and you can choose right away. Status, context and model follow when `abtop` has
answered (`Status wird geladen …` until then). No entry changes its place meanwhile, and one
whose session has ended says `— beendet`. While you search, the list stays as it is; `Ctrl-R`
reads it anew, without the search, and brings the details. With
an older `fzf` and in the numbered menu the whole list comes at the end, and the picker says
that it is loading meanwhile.

**Works locally and over SSH.** When invoked via the restricted `command=` key, SSH closes automatically when the user presses `q` (the picker exits → SSH session ends).

---

## Remote access

| Layer | Detail |
|---|---|
| Discovery | `macbook.local` — Bonjour/mDNS, no config needed on the same network |
| Auth | SSH key (`~/.ssh/authorized_keys`), restricted via `command=` |
| Entry point | `claude-remote-pick` — lists sessions, lets you attach |
| After attach | Full tmux session; `Ctrl-b d` detaches, returns to picker |

### Security note

The `command=` restriction in `authorized_keys` restricts the **entry point** to `claude-remote-pick`. However, once you select a session and attach to it, you have full interactive access to that tmux session. **Treat the iPad SSH key as a full-access login key, not a sandbox.**

### iPad / Blink Shell notes

If typing `~` at the new-session directory prompt produces `^[n` (or similar) instead of a tilde, that is a **client-side** Blink mapping, not a bug here: Blink sends the Option key as Meta, and on a German keyboard `~` is `Option+N` — so it arrives as `ESC n`. Fix it in Blink's keyboard/modifier settings, or sidestep it entirely: press Enter (uses `$CR_NEW_DIR`), type a bare project name, or type an absolute path. Cursor keys at that prompt edit the line via readline (the prompt reads with `read -e`).

---

## Environment seams

These variables let you substitute the real tools in tests or advanced configurations:

| Variable | Default | Purpose |
|---|---|---|
| `CR_TMUX` | `tmux` | tmux command (override in tests with a stub) |
| `CR_ABTOP` | `abtop` | abtop command (override to test fallback path) |
| `CR_SSH_PORT` | `22` | port probed to detect whether sshd is listening |
| `CR_COLOR` | `0` | set to `1` to ANSI-colour the status glyph and context % |
| `CR_ANCHOR` | `_cr_anchor` | name of the hidden tmux holding session (see `cr_ensure_anchor`, the Keychain anchor) |
| `CR_ANCHOR_INTERVAL` | `60` | install-time: seconds between the LaunchAgent's self-heal checks (`StartInterval`) |
| `CR_NEW_DIR` | `~/Projects` | base directory the picker's `＋ neue Session` prompt offers on empty input and resolves a bare project name against (`myproject` → `~/Projects/myproject`) |
| `CR_LOCALE` | `de_DE.UTF-8` | UTF-8 locale pinned before any tmux server is born so picker/iPad panes handle pasted multibyte text (falls back to `en_US.UTF-8`, then `C.UTF-8`; only a locale `locale -a` lists is used) |
| `CR_EXIT_DIR` | `<tmpdir>/claude-remote-exit` | directory where the `pane-died` hooks drop a session's captured post-exit output for the wrapper/picker to drain (override in tests with an isolated dir) |

`claude` is resolved from `PATH` at launch time; there is no env seam for it.

---

## Development

```bash
make test       # run bats test suite
make lint       # shellcheck all shell files
make fmt        # format with shfmt (writes in place)
make fmt-check  # check formatting without writing
```

Tests live in `tests/`. Fixtures and helper stubs are in `tests/fixtures/` and `tests/helpers.bash`.

### macOS Local Network privacy

macOS attributes LAN access to the *responsible process* — for claude-remote that is the tmux server. A daemonized tmux is never a live LaunchServices-tracked app, so it can never be granted the Local Network permission (embedding an `Info.plist` in the tmux binary — `sign-tmux` — was a dead end). Instead, `install.sh` builds and ad-hoc-signs `~/Applications/ClaudeRemoteAnchor.app` — a tiny stub that `exec`s `claude-remote-pick --supervise-anchor` — and the anchor LaunchAgent launches it via `open`. Because the app is a live, grantable responsible process that births and supervises the tmux server, a one-time "Allow" on the macOS Local Network prompt covers every session's children (git/curl/tea/uv). The grant lives on the app's bundle identity (ad-hoc cdhash, kept stable by build-once), so it survives `brew upgrade tmux` and reboots. Activation needs a one-time anchor restart — re-login or `tmux kill-server`.

git also works independently via the SSH `insteadOf` rule (no `kill-server` needed, sessions are preserved):

```bash
git config --global url."ssh://git@<host>:<ssh-port>/".insteadOf "http://<host>:<http-port>/"
```

To confirm a block is Local Network Privacy rather than the network: `nc -z <host> <port>` (Apple-signed, exempt) succeeds from a session where Homebrew `curl`/`git` report `no route to host`.

### UTF-8 input (locale)

A stripped environment (the SSH forced command, launchd) leaves `LANG`/`LC_*` empty, so a tmux server born there runs on the C/US-ASCII locale. tmux still *renders* UTF-8 (the client sets its utf8 flag), but the ASCII input layer mangles **pasted** multibyte UTF-8 — e.g. `Für` arrives as `F√ºr` and box-drawing as `‚îÄ` (a deterministic decode-as-MacRoman / re-encode-as-UTF-8 corruption). `claude-remote` fixes this itself, under both names: `cr_ensure_utf8_locale` pins a UTF-8 locale before any server is born, so picker- and iPad-born sessions paste correctly out of the box. Override the target with `CR_LOCALE` (default `de_DE.UTF-8`). Caveat: the fix only applies to **newly** born tmux servers — an already-running server keeps its old ASCII birth locale until `tmux kill-server` (when no session is open) reloads it.

---

## Manual Acceptance

The following checks require a live TTY, a running tmux server, or the iPad. They cannot be automated in the bats suite and must be verified manually before each release.

1. **Basic launch and session naming**
   Run `claude-remote -l demo` inside any git repo. Confirm Claude starts and the terminal is attached. In a second terminal: `tmux ls` → the list contains a session named `demo-<pid>`.

2. **Detach and picker metadata**
   Detach with `Ctrl-b d`. Run `claude-remote-pick`. Confirm the `demo` session appears with abtop metadata columns (status, context %, model). Press `q` to exit the picker.

3. **Remote attach from iPad**
   Connect from the iPad: `ssh macbook.local` (using the restricted key). Confirm the picker menu appears immediately. Select the `demo` session → confirm attachment. Press `Ctrl-b d` → confirm you land back in the picker. Press `q` → confirm the SSH connection closes.

4. **Sessions outside claude-remote**
   Start a bare `claude` invocation (not through the wrapper — e.g., run `claude` directly without `claude-remote`). Run `claude-remote-pick`. Confirm this session does **not** appear as a selectable entry but is listed (by its project until it has a title) under `Ohne claude-remote (nicht attachbar):`, with `Terminal` as its origin.

5. **abtop fallback**
   Temporarily rename the `abtop` binary (e.g., `mv $(which abtop) $(which abtop).bak`). Run `claude-remote-pick`. Confirm sessions are still listed via the tmux fallback and the fallback notice is shown. Restore the binary afterwards.
