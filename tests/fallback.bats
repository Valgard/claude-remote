bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "--list shows status, context, model and what each session is doing" {
  a_claude "$(cr_make_session ruht)" eins idle sid-a
  a_claude "$(cr_make_session rechnet)" zwei busy sid-b
  a_claude "$(cr_make_session fragt)" drei waiting sid-c 'permission prompt'
  transcript sid-a "$(turn claude-opus-5-5 70000)"
  transcript sid-b "$(turn claude-sonnet-5-5 500000 "$(tool t1 Edit '{"file_path":"/x/src/main.rs"}')")"
  transcript sid-c "$(turn claude-opus-5-5 850000)"
  run claude-remote-pick --list
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  grep -qE '^ruht	○ eins #[0-9]+ +7% opus +$' <<<"$output"
  grep -qE '^rechnet	► zwei #[0-9]+ +50% sonnet Edit main\.rs$' <<<"$output"
  grep -qE '^fragt	◐ drei #[0-9]+ +85% opus +wartet auf Freigabe$' <<<"$output"
}

@test "--list is empty when claude reports no session and none is ours" {
  no_claude
  run claude-remote-pick --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  $CR_TMUX new-session -d -s shell -- sh
  run claude-remote --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a session claude-remote started is listed and attachable before claude reports it" {
  # It may still be loading its .envrc. Missing without a word, it would look as if gone.
  cd "$BATS_TEST_TMPDIR"
  neu="$(claude-remote --no-attach -l neu 2>/dev/null)"
  a_claude "$(cr_make_session alt)" bekannt
  run --separate-stderr claude-remote --list
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == "alt	○ bekannt #"* ]]
  grep -qE "^$neu	· neu #${neu##*-} +— —" <<<"${lines[1]}"
  attach_spy
  run claude-remote --attach "$neu" </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t =$neu" ]
  # By its title, too, once it has one; and when claude reports nobody at all.
  $CR_TMUX select-pane -t "=$neu:" -T '✳ Umbau'
  no_claude
  run claude-remote --attach Umbau </dev/null
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$ATTACH_LOG")" -eq 2 ]
  [ "$(tail -n 1 "$ATTACH_LOG")" = "attach -t =$neu" ]
}

@test "without a report the list still names each session by its title" {
  # "Projects-48394" tells nobody which of ten sessions it is. Claude Code's own title is in
  # tmux; a pane without one (untitled, or never set by claude) keeps the tmux name alone.
  for s in mit-titel ohne-titel fremder-titel _cr_anchor; do cr_make_session "$s" >/dev/null; done
  $CR_TMUX select-pane -t mit-titel -T '✳ Umbau: Menü & (Liste)'
  $CR_TMUX select-pane -t ohne-titel -T '✳ Claude Code'
  $CR_TMUX select-pane -t fremder-titel -T 'mein-rechner.local'
  export CR_AGENTS=false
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

@test "without a report the newest session stands on top, as with one" {
  for s in b-alt a-mittel c-neu; do
    cr_make_session "$s" >/dev/null
    sleep 1.1 # tmux knows the creation to the second
  done
  CR_AGENTS=false run --separate-stderr claude-remote --list
  [ "$(cut -f1 <<<"$output" | tr '\n' ' ')" = 'c-neu a-mittel b-alt ' ]
}

@test "without a report --attach finds a session by its title, too" {
  one_session
  cr_make_session andere >/dev/null
  $CR_TMUX select-pane -t andere -T '✳ ABC-124'
  export CR_AGENTS=false
  run claude-remote --attach ABC-123 </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t =Projects-1" ]
  [[ "$output" == *"nur Titel und Namen aus tmux durchsucht"* ]]
  # Part of a title is no attach, but the menu on the candidates, as with a report. The title as
  # the list shows it, with the tmux name behind it, is not a title.
  rm "$ATTACH_LOG"
  run claude-remote --attach abc-12 <<<q
  [ ! -e "$ATTACH_LOG" ]
  [[ "$output" == *"ABC-123"*"ABC-124"* || "$output" == *"ABC-124"*"ABC-123"* ]]
}

@test "--list falls back to tmux session names when the report fails" {
  cr_make_session standalone >/dev/null
  run claude-remote-pick --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"standalone"* ]]
  [[ "$output" == *"(claude agents nicht verfügbar"* ]]
}

@test "--list lists the live session on stdout and the outside one in the footnote" {
  pid="$(cr_make_session live)"
  a_claude "$pid" liveproj
  a_claude 999999 ghostproj
  echo running >"$FAKE_PS_DIR/999999.lstart"
  run --separate-stderr claude-remote-pick --list
  [ "$status" -eq 0 ]
  # the display shows the live project, not the frozen tmux session name…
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
  a_claude "$1" liveproj
  a_claude 999999 ghostproj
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

@test "claude-remote --list without a report lists the tmux sessions and notes it on stderr" {
  cr_make_session live >/dev/null
  run --separate-stderr env -u TMUX claude-remote --list
  [ "$status" -eq 0 ]
  [ "$output" = "live"$'\t'"live" ]
  [[ "$stderr" == *"claude agents nicht verfügbar"* ]]
}

@test "claude-remote --list without a server lists nothing, exits 0 and births none" {
  # The failing tmux query inside the fallback must not become the exit status.
  run --separate-stderr env -u TMUX claude-remote --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"claude agents nicht verfügbar"* ]]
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
