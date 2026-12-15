load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "cr_abtop_sessions emits one TSV row per claude session" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export ABTOP_FIXTURE="${REPO_ROOT}/tests/fixtures/abtop-sample.json"
  run cr_abtop_sessions
  [ "$status" -eq 0 ]
  # 2 claude sessions, codex excluded
  [ "${#lines[@]}" -eq 2 ]
  # columns: pid \t project \t status \t ctx% \t model \t task
  [[ "${lines[0]}" == 84717$'\t'claude-remote$'\t'Executing$'\t'* ]]
  [[ "${lines[1]}" == 90001$'\t'demo$'\t'Idle$'\t'* ]]
}

@test "cr_abtop_sessions returns non-zero when abtop fails" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  unset ABTOP_FIXTURE   # stub exits 1
  run cr_abtop_sessions
  [ "$status" -ne 0 ]
}

# --- an abtop that takes its time ---------------------------------------------------------

# took <seconds at most> <command…>: run it and fail when it took longer.
took() {
  local max="$1" start=$SECONDS
  shift
  run "$@"
  [ $((SECONDS - start)) -le "$max" ] || {
    echo "took $((SECONDS - start)) s" >&2
    return 1
  }
}

@test "cr_abtop_sessions gives up on an abtop that takes too long, and ends it" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  CR_ABTOP="$(stub abtop-slow "echo \$\$ >'$BATS_TEST_TMPDIR/abtop.pid'; exec sleep 60")"
  CR_ABTOP_TIMEOUT=1
  took 4 cr_abtop_sessions
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  gone() { ! kill -0 "$(cat "$BATS_TEST_TMPDIR/abtop.pid")" 2>/dev/null; }
  cr_await 3 gone
}

@test "an abtop that cannot even be ended holds nothing up" {
  # Waiting inside the kernel, as the lsof it runs was seen to for two minutes, a process
  # reacts to no signal. Stood in for by a child that outlives abtop and keeps its output
  # open: whoever waits for the end of that output waits for the child.
  cr_make_session lebt >/dev/null
  CR_ABTOP="$(stub abtop-stuck "sleep 12 3>&- & exec sleep 60 3>&-")"
  export CR_ABTOP CR_ABTOP_TIMEOUT=1
  took 5 bash -c 'claude-remote --list 3>&-'
  [ "$status" -eq 0 ]
  [[ "$output" == *"lebt"* ]]
  [[ "$output" == *"(abtop braucht länger als 1 s — reduzierte Anzeige)"* ]]
  # macOS' own bash, which the iPad's connection gets.
  [ -x /bin/bash ] || return 0
  took 5 /bin/bash -c "/bin/bash '$REPO_ROOT/bin/claude-remote' --list 3>&-"
  [[ "$output" == *"lebt"*"länger als 1 s"* ]]
}

@test "an abtop that answers just in time is believed, and 0 is no limit" {
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export ABTOP_FIXTURE="${REPO_ROOT}/tests/fixtures/abtop-sample.json"
  local real="$CR_ABTOP"
  CR_ABTOP="$(stub abtop-late "sleep 2; exec '$real' \"\$@\"")"
  for limit in 6 0; do
    CR_ABTOP_TIMEOUT=$limit
    run cr_abtop_sessions
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -ge 1 ]
  done
}

@test "the limit is not shorter than it says" {
  # SECONDS counts whole ones, so a limit of 1 ended after anything from 0 to 1 s.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export ABTOP_FIXTURE="${REPO_ROOT}/tests/fixtures/abtop-sample.json"
  local real="$CR_ABTOP"
  CR_ABTOP="$(stub abtop-late "sleep 0.7; exec '$real' \"\$@\"")"
  CR_ABTOP_TIMEOUT=1
  for _ in 1 2 3 4 5; do
    run cr_abtop_sessions
    [ "$status" -eq 0 ]
  done
}

@test "an abtop that fails is told from a slow one at once, whatever it leaves behind" {
  # Its child must not hold the pipe the rows come through, not even as the copy bash makes
  # of a descriptor it redirects.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  CR_ABTOP="$(stub abtop-crash 'sleep 9 <&- >&- 2>&- 3>&- & exit 3')"
  CR_ABTOP_TIMEOUT=6
  took 2 cr_abtop_sessions
  [ "$status" -eq 1 ]
}

@test "an abtop that has ended is not signalled any more" {
  # Its pid may be somebody else's by the time the limit is up.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  export ABTOP_FIXTURE="${REPO_ROOT}/tests/fixtures/abtop-sample.json"
  stub jq 'exec sleep 8 3>&-' >/dev/null
  kill() { echo "$*" >>"$BATS_TEST_TMPDIR/kills"; }
  CR_ABTOP_TIMEOUT=1
  took 4 cr_abtop_sessions
  [ "$status" -eq 3 ]
  [ ! -e "$BATS_TEST_TMPDIR/kills" ]
}

@test "a CR_ABTOP_TIMEOUT that is no number falls back to the default, with a warning" {
  run env CR_ABTOP_TIMEOUT=10s bash -c ". '$REPO_ROOT/lib/claude-remote-lib.sh'; echo \$CR_ABTOP_TIMEOUT"
  [ "${lines[${#lines[@]}-1]}" = 20 ]
  [[ "$output" == *"CR_ABTOP_TIMEOUT"* ]]
}

@test "abtop gets an lsof that does nothing, and only abtop does" {
  # The real one was seen to hang for minutes, for ports the menu does not show.
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  stub lsof "echo x >'$BATS_TEST_TMPDIR/real-lsof'" >/dev/null
  export ABTOP_FIXTURE="${REPO_ROOT}/tests/fixtures/abtop-sample.json"
  local real="$CR_ABTOP"
  CR_ABTOP="$(stub abtop-ports "lsof -i -P -n -sTCP:LISTEN && echo x >'$BATS_TEST_TMPDIR/asked'; exec '$real' \"\$@\"")"
  run cr_abtop_sessions
  [ "$status" -eq 0 ]
  [ -e "$BATS_TEST_TMPDIR/asked" ]
  [ ! -e "$BATS_TEST_TMPDIR/real-lsof" ]
  lsof
  [ -e "$BATS_TEST_TMPDIR/real-lsof" ]
}
