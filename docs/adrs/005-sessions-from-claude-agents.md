# ADR-005: Ask Claude Code itself for the sessions, instead of abtop

- Status: accepted
- Date: 2026-12-15

## Context and Problem Statement

The menu's status, context and model came from `abtop --json`. Each call parsed every running session's whole transcript and ran `lsof`, which took 3 to 18 s on a busy Mac and was once seen to hang inside the kernel for two minutes. A time limit, a dummy `lsof`, a menu that opened on tmux' titles and had its details delivered by a background job, and a special case for an empty report had grown around that.

The values were also wrong more often than anyone had noticed. Compared with the status line Claude Code draws in each session, 5 of 15 context percentages were off, one showing 63 % instead of 13 %: abtop takes a window for 200k tokens until a session has exceeded that, keeps the old value after a compaction, and shows 0 % after an error message. Two sessions that had been idle for ten hours were shown as working. And its session id was a guess, the most recently written transcript of the directory, which had put other sessions' names into the menu.

## Decision Drivers

- Less to maintain: the shell code around abtop was the fastest growing part of this repository.
- A menu on an iPad that is there at once, and right.
- As little dependence as possible on formats Claude Code does not document.

## Considered Options

1. `claude agents --json` for the sessions, and the end of each transcript for context, model and running tool.
2. Keep abtop and what was built around it.
3. Link abtop's library into a program of our own.
4. Read Claude Code's `~/.claude/sessions/<pid>.json` instead of calling `claude agents`.

## Decision Outcome

Chosen: option 1 (`cr_claude_sessions` in `lib/claude-remote-lib.sh`). `claude agents --json` is documented as the way to read session state from outside. It names pid, session id, directory, status and what a waiting session waits for, answers in 0.1 s, and kept answering without `ps`, without network and where no file could be written. What it leaves out is in the last few lines of the transcript. The whole menu now takes 0.4 s for 19 sessions, 0.7 s with every core busy, so nothing needs to be delivered later.

Option 2 keeps the wrong values. Option 3 gathers the data the same way, `lsof` included. Option 4 has the same values in 19 of 19 sessions, but is documented nowhere.

### Consequences

- **Good:** the time limit, the dummy `lsof`, the delayed details with their dependence on fzf 0.73, and the empty-report case are gone, and so is a tool to install.
- **Good:** the session id is exact, so no tier of the displayed name can name another session any more.
- **Good:** the status tells a session that needs an answer (`◐`, with what it waits for) from one that is merely done (`○`). abtop called both waiting.
- **Cost:** context, model and running tool depend on the transcript format, which is undocumented. Where it says nothing the menu shows `—`, never 0 %.
- **Cost:** the context window is not recorded anywhere, so it follows from the model: a list of those that have 1M only as a `[1m]` variant or not at all, everything else has 1M. Opus 4.6 and Sonnet 4.6 as `[1m]` are taken for 200k until they exceed it, abtop's mistake for every model. `CLAUDE_CODE_DISABLE_1M_CONTEXT` is not recognised.
- **Cost:** the undocumented `~/.claude/sessions/<pid>.json` is still read, for the name and origin of sessions outside claude-remote and for the restart, since the report has neither.
- **Accepted:** a claude with another `CLAUDE_CONFIG_DIR`, or whose session file is damaged, is not in the report. One in a tmux pane of its own is listed nevertheless, without details; any other is missing.
- **Accepted:** nothing limits the wait for `claude agents --json`. Nothing was found that makes it hang; should it, the menu hangs with it.

### Confirmation

`tests/sessions.bats` covers the report, the context rules, the windows by model and the last column. `tests/join.bats` and `tests/fallback.bats` cover sessions that are not reported (yet) and a report that fails. On 2026-12-15 the context agreed with Claude Code's own status line in 13 of 15 sessions (with `autoCompactWindow` at 1M; by default that line counts against 400k); the other two had just been compacted, where Claude Code shows 0 % until the next turn and the menu what the compaction left, 3 %.
