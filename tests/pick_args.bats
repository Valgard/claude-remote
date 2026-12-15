bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() { cr_setup; }
teardown() {
  [ -n "${SUP_PID:-}" ] && kill "$SUP_PID" 2>/dev/null
  cr_teardown
}

# No tmux server runs: nothing was started (1 = tmux ran and found none).
no_server() {
  run $CR_TMUX has-session
  [ "$status" -eq 1 ]
}

@test "claude-remote-pick refuses an unknown flag or a bare word instead of opening the menu" {
  cr_agents_spy
  # `--` as well, which under claude-remote hands the rest to claude, and an empty one.
  for arg in --hlep -x ABC-123 -- ""; do
    # </dev/null: a fall-through into the numbered menu reads EOF and quits, not hangs.
    run --separate-stderr claude-remote-pick "$arg" </dev/null
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    grep -qF -- "unbekanntes Argument „${arg}“" <<<"$stderr"
    grep -qF -- 'claude-remote-pick --help' <<<"$stderr"
    [ ! -e "$AGENTS_SPY_MARK" ]
  done
  no_server
}

@test "claude-remote-pick refuses a further argument after a flag instead of dropping it" {
  cr_agents_spy
  # Each flag with one argument more than it takes; --attach and -a take one name, so
  # `--attach meine session` must not quietly look for `meine` alone. The refusal is the
  # only output: without a server --restart, --save and --restore end in an error of their
  # own, so a status alone would not show that they ran first.
  for args in "--list x" "--restart x" "--save x" "--restore a b" "--ensure-anchor x" \
    "--attach meine session" "-a meine session"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run --separate-stderr claude-remote-pick $args </dev/null
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [ "${#stderr_lines[@]}" -eq 1 ]
    grep -qF -- "${args%% *} steht allein" <<<"$stderr"
    [ ! -e "$AGENTS_SPY_MARK" ]
  done
  # Surplus wins over an empty name, which alone exits 1.
  run --separate-stderr claude-remote-pick --attach "" x </dev/null
  [ "$status" -eq 2 ]
  no_server
}

@test "claude-remote-pick --supervise-anchor with a further argument refuses instead of supervising" {
  # In the background, as supervise.bats runs it: a supervisor never returns, so an
  # unchecked one has to be stopped rather than waited for. Its `sleep` outlives it, hence
  # the short interval, and without bats' fd 3, which would hold up the run.
  CR_ANCHOR_INTERVAL=1 claude-remote-pick --supervise-anchor x 2>"$BATS_TEST_TMPDIR/err" 3>&- &
  SUP_PID=$!
  for _ in $(seq 1 50); do
    kill -0 "$SUP_PID" 2>/dev/null || break
    sleep 0.1
  done
  # Not `! kill -0`: bash exempts a negated command from errexit, so the test would go
  # on into `wait` and block on a supervisor that never ends.
  if kill -0 "$SUP_PID" 2>/dev/null; then
    echo "still supervising after 5 s" >&2
    return 1
  fi
  rc=0
  wait "$SUP_PID" || rc=$?
  SUP_PID="" # reaped: teardown must not signal a pid that may be someone else's by then
  [ "$rc" -eq 2 ]
  grep -qF -- '--supervise-anchor steht allein' "$BATS_TEST_TMPDIR/err"
  no_server
}

@test "claude-remote-pick --ensure-anchor alone starts the anchor" {
  # The LaunchAgent's exact call where no compiler built the app; nobody sees a refusal.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh" # for CR_ANCHOR
  run claude-remote-pick --ensure-anchor
  [ "$status" -eq 0 ]
  $CR_TMUX has-session -t "=$CR_ANCHOR"
}

@test "claude-remote-pick --help and -h win over any argument after them" {
  for flag in --help -h; do
    run --separate-stderr claude-remote-pick "$flag" --hlep extra </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == "Usage: claude-remote "* ]]
  done
}
