load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

# --- cr_kill_session -----------------------------------------------------------

@test "cr_kill_session terminates a running session" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session work >/dev/null
  run cr_kill_session work
  [ "$status" -eq 0 ]
  run $CR_TMUX has-session -t work
  [ "$status" -ne 0 ]
}

@test "cr_kill_session refuses to kill the keychain anchor" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  run cr_kill_session "$CR_ANCHOR"
  [ "$status" -ne 0 ]
  run $CR_TMUX has-session -t "$CR_ANCHOR"
  [ "$status" -eq 0 ] # the anchor must survive
}

@test "cr_kill_session removes the session's post-exit capture file" {
  export CR_EXIT_DIR="${BATS_TEST_TMPDIR}/exit"
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session work >/dev/null
  mkdir -p "$CR_EXIT_DIR"
  file="$(cr_exit_file work)"
  printf 'stale capture\n' >"$file"
  [ -f "$file" ]
  run cr_kill_session work
  [ "$status" -eq 0 ]
  [ ! -f "$file" ]
}

@test "cr_kill_session rejects an empty session argument" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  run cr_kill_session ""
  [ "$status" -ne 0 ]
}

# --- a name that another one begins with ------------------------------------------------

# tmux takes a target that no session has for the beginning of a name. Names end in a pid,
# so an ended demo-1234 would stand for a running demo-12345.

@test "cr_kill_session ends no session whose name merely begins like the ended one" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session demo-12345 >/dev/null
  run cr_kill_session demo-1234
  [ "$status" -ne 0 ]
  $CR_TMUX has-session -t =demo-12345
}

@test "cr_reattach neither attaches nor arms a session whose name merely begins like it" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_make_session demo-12345 >/dev/null
  run cr_reattach demo-1234 0
  [ "$status" -ne 0 ]
  [[ "$output" == *"can't find session"* ]]
  [ -z "$($CR_TMUX show-options -wqv -t =demo-12345: remain-on-exit)" ]
  [ -z "$($CR_TMUX show-hooks -w -t =demo-12345: | grep pane-died || true)" ]
  # And the one it means is armed.
  cr_configure_exit_capture demo-12345
  [ "$($CR_TMUX show-options -wqv -t =demo-12345: remain-on-exit)" = on ]
  $CR_TMUX show-hooks -w -t =demo-12345: | grep pane-died | grep -qE 'kill-session -t "?=demo-12345"?$'
}
