load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

# --- pure helpers: exit dir / file / buffer naming ------------------------------

@test "cr_exit_dir honours a CR_EXIT_DIR override" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  run env CR_EXIT_DIR=/tmp/cr-xyz bash -c \
    "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; cr_exit_dir"
  [ "$status" -eq 0 ]
  [ "$output" = "/tmp/cr-xyz" ]
}

@test "cr_exit_dir defaults to a claude-remote-exit dir under the temp dir" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  run bash -c "unset CR_EXIT_DIR; source '${REPO_ROOT}/lib/claude-remote-lib.sh'; cr_exit_dir"
  [ "$status" -eq 0 ]
  [[ "$output" == *"claude-remote-exit" ]]
}

@test "cr_exit_file places a sanitised session name under the exit dir" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  run env CR_EXIT_DIR=/tmp/cr-xyz bash -c \
    "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; cr_exit_file 'proj/with space-123'"
  [ "$status" -eq 0 ]
  # stays inside the dir, odd characters collapsed to underscores
  [ "$output" = "/tmp/cr-xyz/proj_with_space-123" ]
}

@test "cr_exit_buf derives a path-free, sanitised buffer name from the session" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  run cr_exit_buf 'proj/with space-123'
  [ "$status" -eq 0 ]
  [[ "$output" != *"/"* ]]          # buffer names carry no path
  [[ "$output" == *"proj_with_space-123" ]]
}

# --- cr_drain_exit_output ------------------------------------------------------

@test "cr_drain_exit_output prints the named session's captured lines, dropping banner and blank padding" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  printf 'SESSION-ID: abc\nResume: claude --resume abc\nPane is dead (status 0, Sun Jun 21)\n\n\n' \
    >"$(cr_exit_file sess-1)"
  run cr_drain_exit_output sess-1
  [ "$status" -eq 0 ]                                  # 0 == something was shown
  [[ "$output" == *"SESSION-ID: abc"* ]]
  [[ "$output" == *"Resume: claude --resume abc"* ]]
  ! grep -q 'Pane is dead' <<<"$output"               # tmux banner filtered out
  [ "$(printf '%s\n' "$output" | tail -1)" = "Resume: claude --resume abc" ]  # trailing blanks trimmed
}

@test "cr_drain_exit_output does NOT delete the file, so a second attached client can read it too" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="$(mktemp -d)"
  printf 'Resume: claude --resume abc\n' >"$(cr_exit_file sess-1)"
  run cr_drain_exit_output sess-1               # first client (e.g. iTerm)
  [ "$status" -eq 0 ]
  [[ "$output" == *"Resume: claude --resume abc"* ]]
  [ -e "$(cr_exit_file sess-1)" ]              # file survives for other clients
  run cr_drain_exit_output sess-1               # second client (e.g. the iPad picker)
  [ "$status" -eq 0 ]
  [[ "$output" == *"Resume: claude --resume abc"* ]]
}

@test "cr_drain_exit_output stays silent on stderr when the capture file is unreadable/vanishing" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="$(mktemp -d)"
  printf 'Resume: claude --resume abc\n' >"$(cr_exit_file sess-1)"
  chmod 000 "$(cr_exit_file sess-1)" # exists for [ -f ] but grep can't read it: proxy for a mid-drain unlink
  run --separate-stderr cr_drain_exit_output sess-1
  [ "$status" -ne 0 ]        # nothing shown
  [ -z "$stderr" ]           # no "Permission denied"/"No such file" noise leaks out
  chmod 644 "$(cr_exit_file sess-1)" 2>/dev/null || true
}

@test "cr_drain_exit_output returns non-zero and prints nothing when the session has no capture" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="$(mktemp -d)" # empty dir
  run cr_drain_exit_output some-session
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "cr_drain_exit_output drops a capture that is only banner and blanks" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  printf '   Pane is dead (status 0, x)\n\n\n' >"$(cr_exit_file sess-1)" # leading spaces: tolerant filter
  run cr_drain_exit_output sess-1
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "cr_drain_exit_output drops the signal-death banner too (Ctrl-C/kill, not just status N)" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  # tmux writes "(signal int, …)" — not "(status N, …)" — when the pane is killed
  # by a signal (Ctrl-C, kill). The banner is noise either way and must be dropped.
  printf 'Pane is dead (signal int, Tue Jun 23 10:33:00 2026)\n\n\n' >"$(cr_exit_file sess-1)"
  run cr_drain_exit_output sess-1
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "cr_drain_exit_output drains ONLY the named session, never another session's leftover" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  printf 'mine: claude --resume mine\n' >"$(cr_exit_file sessA)"
  printf 'stale: claude --resume iter-16.1\n' >"$(cr_exit_file sessB)" # a different session's leftover
  run cr_drain_exit_output sessA
  [ "$status" -eq 0 ]
  [[ "$output" == *"mine: claude --resume mine"* ]]
  ! grep -q 'iter-16.1' <<<"$output"           # never shows another session's leftover
  [ -e "$(cr_exit_file sessB)" ]               # other session's file untouched
}

# --- cr_reap_exit_files --------------------------------------------------------

@test "cr_reap_exit_files removes stale capture files but keeps fresh ones" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  printf 'fresh\n' >"$(cr_exit_file fresh-sess)"
  printf 'old\n' >"$(cr_exit_file old-sess)"
  # backdate the stale one well past the reap grace
  touch -t "$(date -v-10M +%Y%m%d%H%M 2>/dev/null || date -d '10 min ago' +%Y%m%d%H%M)" "$(cr_exit_file old-sess)"
  run cr_reap_exit_files
  [ "$status" -eq 0 ]
  [ -e "$(cr_exit_file fresh-sess)" ] # recent capture, a client may still read it
  [ ! -e "$(cr_exit_file old-sess)" ] # long dead, reaped
}

@test "cr_reap_exit_files is a no-op when the exit dir does not exist" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="$(mktemp -u)" # does not exist
  run cr_reap_exit_files
  [ "$status" -eq 0 ]
}

# --- cr_configure_exit_capture -------------------------------------------------

@test "cr_configure_exit_capture turns on remain-on-exit for the session" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session work >/dev/null
  cr_configure_exit_capture work
  run bash -c "$CR_TMUX show-options -w -t work remain-on-exit"
  [[ "$output" == *"on"* ]]
}

@test "cr_configure_exit_capture installs a pane-died hook that captures, saves and kills" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session work >/dev/null
  cr_configure_exit_capture work
  run bash -c "$CR_TMUX show-hooks -w -t work" # pane-died is a window-scoped hook
  [[ "$output" == *"pane-died"* ]]
  [[ "$output" == *"capture-pane"* ]]
  [[ "$output" == *"save-buffer"* ]]
  [[ "$output" == *"kill-pane"* ]]
  [[ "$output" != *"kill-session"* ]] # it would take a second pane's claude along
}

@test "cr_configure_exit_capture is idempotent (hook not duplicated on re-config)" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session work >/dev/null
  cr_configure_exit_capture work
  cr_configure_exit_capture work
  run bash -c "$CR_TMUX show-hooks -w -t work | grep -c kill-pane"
  [ "$output" = "1" ]
}

# --- a second pane in the same window --------------------------------------------------

# two_panes: the armed session work with a second pane; their ids in $claude and $second, and
# their pids in $claude_pid and $second_pid. Another session, other, has nothing to do with it.
two_panes() {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="${BATS_TEST_TMPDIR}/exit"
  $CR_TMUX new-session -d -s other 'exec sleep 60'
  claude_pid="$(cr_make_session work)"
  cr_configure_exit_capture work
  claude="$($CR_TMUX display-message -p -t =work: '#{pane_id}')"
  second_pane
}
second_pane() {
  second="$($CR_TMUX split-window -t =work: -P -F '#{pane_id}' 'echo said by the second; exec sleep 60')"
  second_pid="$($CR_TMUX display-message -p -t "$second" '#{pane_pid}')"
}
panes_are() { [ "$($CR_TMUX list-panes -t =work: -F '#{pane_id}' 2>/dev/null | paste -sd' ' -)" = "$1" ]; }
gone() { ! $CR_TMUX has-session -t =work 2>/dev/null; }

@test "closing a second pane leaves the session and its claude running, whichever pane is active" {
  two_panes
  kill "$second_pid"
  cr_await 5 panes_are "$claude"
  kill -0 "$claude_pid"
  second_pane
  $CR_TMUX select-pane -t "$claude" # tmux must not close the active one instead
  kill "$second_pid"
  cr_await 5 panes_are "$claude"
  kill -0 "$claude_pid"
  [ ! -e "$(cr_exit_file work)" ] # what it said is not claude's last output
}

@test "when claude ends, only a second pane keeps the session" {
  two_panes
  kill "$claude_pid"
  cr_await 5 panes_are "$second"
  kill -0 "$second_pid"
  kill "$second_pid"
  cr_await 5 gone
}

@test "a pane that is gone before its hook has run costs no other session a pane" {
  # kill-pane without a target would then take the active pane of another session.
  two_panes
  $CR_TMUX set-hook -t =work: 'pane-died[0]' "kill-pane -t $second"
  kill "$second_pid"
  cr_await 5 panes_are "$claude"
  sleep 0.5 # for the rest of the hook
  kill -0 "$claude_pid"
  $CR_TMUX has-session -t =other
}

@test "claude's last output is shown once the session is over, not a second pane's" {
  export FAKE_CLAUDE_EXIT_LINES='claude --resume 1234-abcd\n' FAKE_CLAUDE_EXIT_DELAY=1
  two_panes
  cr_await 5 panes_are "$second" # claude has ended first
  attach_spy                     # an attach that ends as with a detach
  run cr_attach_and_drain work 0
  [ "$status" -eq 0 ]
  [ -z "$output" ] # the session goes on
  kill "$second_pid"
  cr_await 5 gone
  run cr_attach_and_drain work 0
  [[ "$output" == *"claude --resume 1234-abcd"* ]]
  [[ "$output" != *"said by the second"* ]]
}

# --- end to end: cr_launch arms capture; the hook writes the file on exit -------

@test "a launched session captures Claude's post-exit output to its file" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  export FAKE_CLAUDE_EXIT_LINES='SESSION-ID: e2e-xyz\nResume: claude --resume e2e-xyz\n'
  export FAKE_CLAUDE_EXIT_DELAY=1
  run cr_launch proj 0 0 -- # attach=0, wait=0 -> creates+arms, prints the name
  [ "$status" -eq 0 ]
  sess="$output"
  file="$(cr_exit_file "$sess")"
  # the pane-died hook writes the file ~1s later, after fake-claude exits
  for _ in $(seq 1 40); do
    [ -s "$file" ] && break
    sleep 0.1
  done
  [ -s "$file" ]
  grep -q 'SESSION-ID: e2e-xyz' "$file"
  grep -q 'Resume: claude --resume e2e-xyz' "$file"
}

# --- cr_attach_and_drain / cr_reattach -----------------------------------------

@test "cr_attach_and_drain drains a pending capture and does not block with wait=0" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  d="$(mktemp -d)"
  export CR_EXIT_DIR="$d"
  printf 'SESSION-ID: drainme\n' >"$(cr_exit_file ghost)"
  # The bare attach to a non-existent session fails fast (no tty / no session);
  # the drain must still run afterwards, and wait=0 must not pause.
  run cr_attach_and_drain ghost 0
  [[ "$output" == *"SESSION-ID: drainme"* ]]
}

@test "cr_reattach arms capture on a pre-existing (foreign) session" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="$(mktemp -d)"
  cr_make_session work >/dev/null # a session NOT born via cr_launch
  run cr_reattach work 0          # attach fails (no tty) but configure runs first
  run bash -c "$CR_TMUX show-options -w -t work remain-on-exit"
  [[ "$output" == *"on"* ]]
}
