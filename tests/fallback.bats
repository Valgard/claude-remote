bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "--list shows abtop-enriched rows for attachable sessions" {
  pid="$(cr_make_session proj)"
  # Build an abtop fixture whose pid matches the live pane pid.
  fixture="$(mktemp)"
  cat > "$fixture" <<JSON
{ "sessions": [ { "agent_cli":"claude","pid":${pid},"project_name":"proj","status":"Idle","model":"opus","context_percent":7,"current_task":"hello" } ] }
JSON
  export ABTOP_FIXTURE="$fixture"
  run claude-remote-pick --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"proj"* ]]
  [[ "$output" == *"○"* ]] # Idle renders as a glyph, not the word
  [[ "$output" == *"hello"* ]]
}

@test "--list is empty when abtop reports no claude sessions" {
  fixture="$(mktemp)"; printf '{ "sessions": [] }' > "$fixture"
  export ABTOP_FIXTURE="$fixture"
  run claude-remote-pick --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "--list and --attach fall back to tmux when abtop sees no session though claude runs" {
  # Without a working ps abtop reports an empty list and exits 0; the menu then came up
  # empty, without a word, while every session was still running.
  cr_claude_pane lebt
  printf '{ "sessions": [] }' >"$BATS_TEST_TMPDIR/none.json"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/none.json"
  run --separate-stderr claude-remote --list
  [ "$status" -eq 0 ]
  [ "$(cut -f1 <<<"$output")" = "lebt" ]
  [ "$stderr" = "(abtop sieht keine Session — reduzierte Anzeige)" ]
  attach_spy
  run claude-remote --attach lebt </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t =lebt" ]
  [[ "$output" == *"(abtop sieht keine Session — nur Titel und Namen aus tmux durchsucht)"* ]]
}

@test "--list falls back for a claude whose process has another name, too" {
  # The native installer names the file after its version, a shim reports its interpreter.
  # A session claude-remote launched is known by the pid in its name (the stub runs sleep).
  cd "$BATS_TEST_TMPDIR"
  sess="$(claude-remote --no-attach -l proj 2>/dev/null)"
  [ "$($CR_TMUX display-message -p -t "$sess" '#{pane_current_command}')" != claude ]
  printf '{ "sessions": [] }' >"$BATS_TEST_TMPDIR/none.json"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/none.json"
  run --separate-stderr claude-remote --list
  [ "$(cut -f1 <<<"$output")" = "$sess" ]
  [[ "$stderr" == *"abtop sieht keine Session"* ]]
}

@test "--attach finds a tmux name when abtop takes too long, and says why only those" {
  cr_make_session lebt >/dev/null
  attach_spy
  export CR_ABTOP="$(stub abtop-slow 'exec sleep 60')" CR_ABTOP_TIMEOUT=1
  run claude-remote --attach lebt </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t =lebt" ]
  [[ "$output" == *"(abtop braucht länger als 1 s — nur Titel und Namen aus tmux durchsucht)"* ]]
}

@test "without abtop the list still names each session by its title" {
  # "Projects-48394" tells nobody which of ten sessions it is. Claude Code's own title is in
  # tmux; a pane without one (untitled, or never set by claude) keeps the tmux name alone.
  for s in mit-titel ohne-titel fremder-titel _cr_anchor; do cr_make_session "$s" >/dev/null; done
  $CR_TMUX select-pane -t mit-titel -T '✳ Umbau: Menü & (Liste)'
  $CR_TMUX select-pane -t ohne-titel -T '✳ Claude Code'
  $CR_TMUX select-pane -t fremder-titel -T 'mein-rechner.local'
  export CR_ABTOP=false
  run --separate-stderr claude-remote --list
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  grep -qxF "mit-titel	Umbau: Menü & (Liste) (mit-titel)" <<<"$output"
  grep -qxF "ohne-titel	ohne-titel" <<<"$output"
  grep -qxF "fremder-titel	fremder-titel" <<<"$output"
  # And in the menu.
  run claude-remote --pick <<<q
  [[ "$output" == *") Umbau: Menü & (Liste) (mit-titel)"* ]]
}

@test "without abtop the newest session stands on top, as abtop lists them" {
  for s in b-alt a-mittel c-neu; do
    cr_make_session "$s" >/dev/null
    sleep 1.1 # tmux knows the creation to the second
  done
  CR_ABTOP=false run --separate-stderr claude-remote --list
  [ "$(cut -f1 <<<"$output" | tr '\n' ' ')" = 'c-neu a-mittel b-alt ' ]
}

@test "without abtop --attach finds a session by its title, too" {
  one_session
  cr_make_session andere >/dev/null
  $CR_TMUX select-pane -t andere -T '✳ ABC-124'
  export CR_ABTOP=false
  run claude-remote --attach ABC-123 </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t =Projects-1" ]
  [[ "$output" == *"nur Titel und Namen aus tmux durchsucht"* ]]
  # Part of a title is no attach, but the menu on the candidates, as with abtop. The title as
  # the list shows it, with the tmux name behind it, is not a title.
  rm "$ATTACH_LOG"
  run claude-remote --attach abc-12 <<<q
  [ ! -e "$ATTACH_LOG" ]
  [[ "$output" == *"ABC-123"*"ABC-124"* || "$output" == *"ABC-124"*"ABC-123"* ]]
}

@test "--list stays empty when abtop sees no session and no pane runs claude" {
  $CR_TMUX new-session -d -s shell -- sh
  printf '{ "sessions": [] }' >"$BATS_TEST_TMPDIR/none.json"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/none.json"
  run claude-remote --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "--list falls back to tmux session names when abtop fails" {
  cr_make_session standalone >/dev/null
  unset ABTOP_FIXTURE   # abtop stub now exits 1
  run claude-remote-pick --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"standalone"* ]]
  [[ "$output" == *"(abtop nicht verfügbar"* ]]
}

@test "--list lists the live session on stdout and the outside one in the footnote" {
  pid="$(cr_make_session live)"
  fixture="$(mktemp)"
  cat > "$fixture" <<JSON
{ "sessions": [
  { "agent_cli":"claude","pid":${pid},"project_name":"liveproj","status":"Idle","model":"opus","context_percent":5,"current_task":"alive" },
  { "agent_cli":"claude","pid":999999,"project_name":"ghostproj","status":"Idle","model":"opus","context_percent":3,"current_task":"gone" }
] }
JSON
  export ABTOP_FIXTURE="$fixture"
  echo running >"$FAKE_PS_DIR/999999.lstart"
  run --separate-stderr claude-remote-pick --list
  [ "$status" -eq 0 ]
  # the display shows abtop's live project, not the frozen tmux session name…
  [[ "$output" == *"liveproj #"* ]]
  # …while the attach key (column 1) stays the tmux session name
  [[ "$output" == "live"$'\t'* ]]
  # the outside (non-attachable) session is NOT shown as a selectable row
  [[ "$output" != *"ghostproj"* ]]
  # …but by name in the footnote
  [[ "$stderr" == *"ghostproj #999999"* ]]
}

# A live session and one outside claude-remote, so --list has a footnote to print.
live_and_ghost_fixture() {
  echo running >"$FAKE_PS_DIR/999999.lstart"
  fixture="$BATS_TEST_TMPDIR/abtop.json"
  cat > "$fixture" <<JSON
{ "sessions": [
  { "agent_cli":"claude","pid":$1,"project_name":"liveproj","status":"Idle","model":"opus","context_percent":5,"current_task":"alive" },
  { "agent_cli":"claude","pid":999999,"project_name":"ghostproj","status":"Idle","model":"opus","context_percent":3,"current_task":"gone" }
] }
JSON
  export ABTOP_FIXTURE="$fixture"
}

@test "claude-remote --list: sessions on stdout, the footnote alone on stderr, none started" {
  # A closed port makes the wrapper's sshd heads-up due, so it would show on stderr
  # if --list ran past the action dispatch.
  export CR_SSH_PORT=1
  live_and_ghost_fixture "$(cr_make_session live)"
  run --separate-stderr env -u TMUX claude-remote --list
  [ "$status" -eq 0 ]
  # stdout holds session rows only, so `| cut -f1` yields attach keys
  [ "$(cut -f1 <<<"$output")" = "live" ]
  [[ "$output" == *"liveproj #"* ]]
  [ "${#stderr_lines[@]}" -eq 2 ]
  [ "${stderr_lines[0]}" = "Ohne claude-remote (nicht attachbar):" ]
  [[ "${stderr_lines[1]}" == *"ghostproj #999999"* ]]
  # a list, not a launch: the server still holds the one session
  [ "$($CR_TMUX list-sessions -F '#{session_name}')" = "live" ]
}

@test "claude-remote --list without abtop lists the tmux sessions and notes it on stderr" {
  cr_make_session live >/dev/null
  unset ABTOP_FIXTURE # abtop stub now exits 1
  run --separate-stderr env -u TMUX claude-remote --list
  [ "$status" -eq 0 ]
  [ "$output" = "live"$'\t'"live" ]
  [[ "$stderr" == *"abtop nicht verfügbar"* ]]
}

@test "claude-remote --list without a server lists nothing, exits 0 and births none" {
  # The failing tmux query inside the fallback must not become the exit status.
  unset ABTOP_FIXTURE
  run --separate-stderr env -u TMUX claude-remote --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"abtop nicht verfügbar"* ]]
  run $CR_TMUX has-session
  [ "$status" -ne 0 ]
}

@test "claude-remote --list exits 0 even when stderr is closed" {
  # Its status must not be the footnote write's: 2 is the status of a misused flag.
  live_and_ghost_fixture "$(cr_make_session live)"
  run bash -c 'env -u TMUX claude-remote --list 2>&-'
  [ "$status" -eq 0 ]
  [ "$(cut -f1 <<<"$output")" = "live" ]
}

@test "claude-remote --list with further arguments refuses and starts nothing" {
  # Otherwise `claude-remote -l x --list` would hand --list to claude itself.
  cr_make_session live >/dev/null
  for args in "--list -l x" "-l x --list" "--no-attach --list" "--list extra"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run env -u TMUX claude-remote $args
    [ "$status" -eq 2 ]
    grep -qF -- '--list steht allein (ohne weitere Argumente).' <<<"$output"
  done
  [ "$($CR_TMUX list-sessions -F '#{session_name}')" = "live" ]
}
