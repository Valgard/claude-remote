load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "cr_join marks attachable sessions S and the rest N, in the same columns" {
  # pane map: pid 84717 is in tmux as session 'cr', 90001 is NOT.
  panemap="$(mktemp)"
  printf '84717\tcr\t0\n' > "$panemap"
  # session rows: pid \t project \t status \t ctx \t model \t task
  rows="$(printf '84717\tclaude-remote\tbusy\t49\topus\tdoing things\n90001\tdemo\tidle\t12\tsonnet\t\n')"

  run bash -c "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; printf '%s\n' \"\$1\" | cr_join \"\$2\"" _ "$rows" "$panemap"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == S$'\t'cr$'\t'84717$'\t'claude-remote$'\t'busy$'\t'* ]]
  # the session column stays empty: there is no tmux session to attach
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[1]}" = $'N\t\t90001\tdemo\tidle\t12\tsonnet\t' ]
}

@test "cr_join emits no N row when all sessions are attachable" {
  panemap="$(mktemp)"
  printf '84717\tcr\t0\n' > "$panemap"
  rows="$(printf '84717\tclaude-remote\tbusy\t49\topus\tx\n')"
  run bash -c "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; printf '%s\n' \"\$1\" | cr_join \"\$2\"" _ "$rows" "$panemap"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" == S$'\t'* ]]
}

@test "cr_join adds a session claude-remote started that claude does not report (yet)" {
  # It is still loading its .envrc, or runs with a config directory of its own. A pane that
  # is neither reported nor ours is none of the menu's business.
  panemap="$(mktemp)"
  printf '84717\tcr-84717\t1\n555\tneu-555\t1\n666\teine-shell\t0\n' > "$panemap"
  rows="$(printf '84717\tclaude-remote\tbusy\t49\topus\tx\tsid')"
  run bash -c "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; printf '%s\n' \"\$1\" | cr_join \"\$2\"" _ "$rows" "$panemap"
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[1]}" = $'S\tneu-555\t555\t\t\t\t\t\t' ]
  # Also when none is reported at all, which must not leave a row of nothing.
  run bash -c "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; echo | cr_join \"\$1\"" _ "$panemap"
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]%%$'\t'*}" = S ]
  [ "${lines[1]%%$'\t'*}" = S ]
}

@test "cr_join keeps a row for each of two claudes in one session" {
  panemap="$(mktemp)"
  printf '555\tneu-555\t1\n777\tneu-555\t0\n888\tneu-555\t0\n' >"$panemap"
  rows="$(printf '777\tp\tbusy\t1\topus\t\ta\n888\tp\tidle\t2\topus\t\tb')"
  run bash -c "source '${REPO_ROOT}/lib/claude-remote-lib.sh'; printf '%s\n' \"\$1\" | cr_join \"\$2\"" _ "$rows" "$panemap"
  [ "$(cut -f1-3 <<<"$output")" = $'S\tneu-555\t777\nS\tneu-555\t888\nS\tneu-555\t555' ]
}
