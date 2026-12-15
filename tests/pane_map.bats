load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "cr_pane_map names the session of each pane, and marks those cr_launch started" {
  # cr_launch puts the pid into the name. A second pane in such a session is not claude's.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  pid="$(cr_make_session demo)"
  ours="$(cd "$BATS_TEST_TMPDIR" && claude-remote --no-attach -l mein 2>/dev/null)"
  $CR_TMUX split-window -d -t "=$ours:" -- sh
  run cr_pane_map
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  grep -qxF "$pid	demo	0" <<<"$output"
  grep -qxF "${ours##*-}	$ours	1" <<<"$output"
  grep -qE "^[0-9]+	$ours	0$" <<<"$output"
}

@test "cr_pane_map is empty when no sessions exist" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  run cr_pane_map
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "cr_pane_map marks a claude whose session was started or named by hand, too" {
  # It would be missing without a word where claude does not report it. One typed into a shell
  # is reported under a pid that is not the pane's, so a mark would list it twice.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_claude_pane von-hand
  cp "$BATS_TEST_TMPDIR/claudebin/claude" "$BATS_TEST_TMPDIR/claudebin/claude-monitor"
  $CR_TMUX new-session -d -s anderes -- "$BATS_TEST_TMPDIR/claudebin/claude-monitor" 60
  $CR_TMUX new-session -d -s schale -- sh
  $CR_TMUX send-keys -t =schale: "$BATS_TEST_TMPDIR/claudebin/claude 60" Enter
  runs() { [ "$($CR_TMUX display-message -p -t =schale: '#{pane_current_command}')" = claude ]; }
  cr_await 5 runs
  run cr_pane_map
  grep -qE '^[0-9]+	von-hand	1$' <<<"$output"
  grep -qE '^[0-9]+	schale	0$' <<<"$output"
  grep -qE '^[0-9]+	anderes	0$' <<<"$output"
}
