bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

LIB="${REPO_ROOT}/lib/claude-remote-lib.sh"

# Claude Code's title prefix (U+2733 + space), spelled as bytes as in pane_title.bats.
PFX=$'\xe2\x9c\xb3 '

# --- cr_session_names: the name a session is shown and found by --------------------

# One resolved S row: S <session> <pid> <project> <status> <ctx> <model> <task> <sid> <title>
resolved_row() {
  printf 'S\t%s\t%s\t%s\tWaiting\t5\topus\ttask\tsid\t%s\n' "$1" "$2" "$3" "$4"
}

@test "cr_session_names names a session by its resolved title" {
  source "$LIB"
  run cr_session_names < <(resolved_row Projects-7 7 Projects ABC-123)
  [ "$status" -eq 0 ]
  [ "$output" = $'Projects-7\tABC-123' ]
}

@test "cr_session_names falls back to the project when there is no title" {
  source "$LIB"
  run cr_session_names < <(resolved_row Projects-7 7 drill-in-row-model "")
  [ "$output" = $'Projects-7\tdrill-in-row-model' ]
}

@test "cr_session_names falls back to the tmux name without its pid suffix" {
  source "$LIB"
  run cr_session_names < <(resolved_row mylabel-7 7 "" "")
  [ "$output" = $'mylabel-7\tmylabel' ]
}

@test "cr_session_names keeps a long title whole, unlike the display" {
  # The display ellipsises names over 38 characters; --attach must still match the
  # name as the user knows it, not its truncated rendering.
  source "$LIB"
  long="Netzwerkprotokoll mit Dateisystem-Funktionen und mehr"
  run cr_session_names < <(resolved_row Projects-7 7 Projects "$long")
  [ "$output" = "Projects-7"$'\t'"$long" ]
  run cr_format_rows < <(resolved_row Projects-7 7 Projects "$long")
  [[ "$output" == *"…"* ]]
}

# --- cr_find_session: the verdict --attach acts on ----------------------------------

# Feed "session<TAB>name" lines, one per argument pair.
names() { printf '%s\t%s\n' "$@"; }

@test "cr_find_session finds a session by its exact name" {
  source "$LIB"
  run cr_find_session ABC-123 < <(names Projects-1 ABC-123 Projects-2 ipad_drawing)
  [ "$output" = $'exact\tProjects-1' ]
}

@test "cr_find_session finds a session by its exact tmux name" {
  source "$LIB"
  run cr_find_session Projects-2 < <(names Projects-1 ABC-123 Projects-2 ipad_drawing)
  [ "$output" = $'exact\tProjects-2' ]
}

@test "cr_find_session prefers the exact name over a longer one containing it" {
  source "$LIB"
  run cr_find_session complete_rewrite < <(names s-1 complete_rewrite_2 s-2 complete_rewrite)
  [ "$output" = $'exact\ts-2' ]
}

@test "cr_find_session leaves two sessions of the same name to the picker" {
  source "$LIB"
  run cr_find_session Projects < <(names Projects-1 Projects Projects-2 Projects)
  [ "$output" = $'ambiguous\tProjects-1\tProjects-2' ]
}

@test "cr_find_session offers only the exact rows when several match exactly" {
  source "$LIB"
  run cr_find_session Projects < <(names Projects-1 Projects Projects-2 Projects Projects-3 Projects_alt)
  [ "$output" = $'ambiguous\tProjects-1\tProjects-2' ]
}

@test "cr_find_session leaves a lone partial match to the picker" {
  # One more Enter in the picker costs less than landing in the wrong session.
  source "$LIB"
  run cr_find_session ABC- < <(names Projects-1 ABC-123 Projects-2 ipad_drawing)
  [ "$output" = $'ambiguous\tProjects-1' ]
}

@test "cr_find_session matches partially regardless of case" {
  source "$LIB"
  run cr_find_session abc-1 < <(names Projects-1 ABC-123)
  [ "$output" = $'ambiguous\tProjects-1' ]
}

@test "cr_find_session matches exactly only with the same case" {
  source "$LIB"
  run cr_find_session abc-123 < <(names Projects-1 ABC-123)
  [ "$output" = $'ambiguous\tProjects-1' ]
}

@test "cr_find_session counts a partial tmux name as a candidate" {
  # A -l label or the start directory lives on only in the tmux name.
  source "$LIB"
  run cr_find_session mylabel < <(names mylabel-7 ABC-123 Projects-2 ipad_drawing)
  [ "$output" = $'ambiguous\tmylabel-7' ]
}

@test "cr_find_session compares names as strings, not as numbers" {
  # awk compares number-like strings numerically unless one side is a string.
  source "$LIB"
  run cr_find_session 1e3 < <(names s-1 1000)
  [ "$output" = "none" ]
  run cr_find_session 042 < <(names s-1 42)
  [ "$output" = "none" ]
}

@test "cr_find_session reports none when nothing contains the name" {
  source "$LIB"
  run cr_find_session nix < <(names Projects-1 ABC-123 Projects-2 ipad_drawing)
  [ "$output" = "none" ]
}

@test "cr_find_session reports none for an empty session list" {
  source "$LIB"
  run cr_find_session ABC-123 </dev/null
  [ "$output" = "none" ]
}

@test "cr_find_session takes the name literally, not as a pattern" {
  source "$LIB"
  run cr_find_session 'A.C-123' < <(names Projects-1 ABC-123)
  [ "$output" = "none" ]
}

@test "cr_find_session keeps a backslash in the name as typed" {
  # awk -v would expand "\b" into a backspace and miss the exact match.
  source "$LIB"
  run cr_find_session 'a\bc' < <(names Projects-1 'a\bc')
  [ "$output" = $'exact\tProjects-1' ]
}

# --- cr_filter_menu: the first draw after an undecided --attach ----------------------

@test "cr_filter_menu keeps only the menu lines of the listed sessions" {
  source "$LIB"
  run cr_filter_menu $'Projects-1\tProjects-3' < <(names Projects-1 'ABC-123 #1' Projects-2 'ipad #2' Projects-3 'x #3')
  [ "$output" = $'Projects-1\tABC-123 #1\nProjects-3\tx #3' ]
}

@test "cr_filter_menu matches session keys whole, not as prefixes or patterns" {
  source "$LIB"
  run cr_filter_menu 'Projects-1' < <(names Projects-1 a Projects-10 b 'Projects.1' c)
  [ "$output" = $'Projects-1\ta' ]
}

# --- cr_shell_quote: the name in the --resume hint ------------------------------------

@test "cr_shell_quote quotes a name so the shell reads it back unchanged" {
  source "$LIB"
  name="it's \$HOME \`x\` Über"
  run cr_shell_quote "$name"
  [ "$output" = "'it'\\''s \$HOME \`x\` Über'" ]
  [ "$(eval "printf '%s' $output")" = "$name" ]
}

@test "cr_shell_quote keeps non-ASCII intact under macOS' bash 3.2" {
  # bash 3.2's printf %q splits a multibyte character into a raw byte and an escape.
  [ -x /bin/bash ] || skip "no /bin/bash"
  run env LANG=de_DE.UTF-8 /bin/bash -c "source '$LIB'; cr_shell_quote 'Übersicht für'"
  [ "$output" = "'Übersicht für'" ]
}

# --- the attach's status: returned for --attach, discarded by cr_launch ---------------

# A tmux stand-in whose attach is refused and whose display-message names a pane pid;
# every other subcommand succeeds silently.
refusing_tmux() {
  stub tmux-refuse 'case "$1" in
  attach) exit 1 ;;
  display-message) echo 4242 ;;
esac
exit 0'
}

@test "cr_attach_and_drain returns the attach's status, after draining" {
  source "$LIB"
  export CR_EXIT_DIR="${BATS_TEST_TMPDIR}/exit"
  mkdir -p "$CR_EXIT_DIR"
  printf 'claude --resume 1234-abcd\n' >"$(cr_exit_file ghost)"
  CR_TMUX="$(refusing_tmux)"
  run cr_attach_and_drain ghost 0
  [ "$status" -eq 1 ]
  [[ "$output" == *"claude --resume 1234-abcd"* ]]
}

@test "cr_launch survives a refused attach under the wrapper's set -e" {
  run env CR_TMUX="$(refusing_tmux)" CR_EXIT_DIR="${BATS_TEST_TMPDIR}/exit" \
    bash -c "set -euo pipefail; source '$LIB'; cr_launch proj 1 0 --; echo nach-dem-launch"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nach-dem-launch"* ]]
}

# --- claude-remote-pick --attach, end to end -----------------------------------------

# A tmux that records every attach instead of performing it (there is no terminal to
# attach under `run`) and passes everything else to the test's own server. The attach
# exits with $ATTACH_RC (default 0), standing in for a tmux that refuses to attach.
attach_spy() {
  ATTACH_LOG="${BATS_TEST_TMPDIR}/attached"
  CR_TMUX="$(stub tmux-spy "if [ \"\$1\" = attach ]; then printf '%s\n' \"\$*\" >>'$ATTACH_LOG'; exit \"\${ATTACH_RC:-0}\"; fi
exec '$CR_REAL_TMUX' -f /dev/null -L '$CR_SOCKET' \"\$@\"")"
  export CR_TMUX
}

# titled_session <name> <title>: a fake-claude session whose pane carries <title> as
# Claude Code would set it; echoes the pane pid.
titled_session() {
  local pid
  pid="$(cr_make_session "$1")"
  # shellcheck disable=SC2086
  $CR_TMUX select-pane -t "$1" -T "${PFX}$2"
  printf '%s\n' "$pid"
}

# abtop_fixture <pid>…: an abtop report listing each pid as a waiting claude session. A
# pid no pane carries stands for a claude running outside claude-remote — given a
# $FAKE_PS_DIR/<pid>.lstart, without which it counts as ended and is not listed.
abtop_fixture() {
  local f="${BATS_TEST_TMPDIR}/abtop.json" sep="" pid
  {
    printf '{ "sessions": ['
    for pid in "$@"; do
      printf '%s{ "agent_cli":"claude","pid":%s,"project_name":"Projects","status":"Waiting","model":"opus","context_percent":5,"current_task":"waiting" }' "$sep" "$pid"
      sep=","
    done
    printf '] }\n'
  } >"$f"
  export ABTOP_FIXTURE="$f"
}

two_sessions() {
  attach_spy
  abtop_fixture "$(titled_session Projects-1 ABC-123)" "$(titled_session Projects-2 ipad_drawing)"
}

@test "--attach without a name says what is missing" {
  attach_spy
  run claude-remote-pick --attach </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"--attach braucht einen Session-Namen"* ]]
  [ ! -e "$ATTACH_LOG" ]
}

@test "--attach attaches the session shown under that name" {
  two_sessions
  run claude-remote-pick --attach ABC-123 </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t Projects-1" ]
}

@test "--attach returns to the shell after the detach, not to the menu" {
  two_sessions
  run claude-remote-pick --attach ABC-123 <<<q
  [ "$status" -eq 0 ]
  [[ "$output" != *"Claude-Sessions:"* ]]
}

@test "--attach shows the session's last output without pausing for a key" {
  two_sessions
  export CR_EXIT_DIR="${BATS_TEST_TMPDIR}/exit"
  mkdir -p "$CR_EXIT_DIR"
  source "$LIB"
  printf 'claude --resume 1234-abcd\n' >"$(cr_exit_file Projects-1)"
  run claude-remote-pick --attach ABC-123 </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"claude --resume 1234-abcd"* ]]
  [[ "$output" != *"Weiter mit Enter"* ]]
}

@test "--attach reports a refused attach through its exit status" {
  # e.g. run from inside a tmux pane: "sessions should be nested with care".
  two_sessions
  export ATTACH_RC=1
  run claude-remote-pick --attach ABC-123 </dev/null
  [ "$status" -eq 1 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t Projects-1" ]
}

@test "-a is the short form of --attach" {
  two_sessions
  run claude-remote-pick -a ipad_drawing </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t Projects-2" ]
}

@test "--attach accepts the exact tmux session name" {
  two_sessions
  run claude-remote-pick --attach Projects-2 </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t Projects-2" ]
}

@test "--attach arms the post-exit capture of the session it attaches" {
  two_sessions
  run claude-remote-pick --attach ABC-123 </dev/null
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2086
  [ "$($CR_TMUX show-options -w -v -t Projects-1 remain-on-exit)" = "on" ]
}

@test "--attach names an unknown session and points at --resume" {
  two_sessions
  run claude-remote-pick --attach 'gibt es nicht' </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"Keine attachbare Session „gibt es nicht“"* ]]
  [[ "$output" == *"claude-remote -- --resume 'gibt es nicht'"* ]]
  [ ! -e "$ATTACH_LOG" ]
}

@test "--attach lists the sessions running outside claude-remote when it finds none" {
  # The --resume hint would start a second process on such a session's conversation.
  attach_spy
  abtop_fixture "$(titled_session Projects-1 ABC-123)" 999999
  echo running >"$FAKE_PS_DIR/999999.lstart"
  run claude-remote-pick --attach outside </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"Keine attachbare Session „outside“"* ]]
  [[ "$output" == *"Ohne claude-remote (nicht attachbar):"* ]]
  [[ "$output" == *"Projects #999999"* ]]
}

@test "--attach lists no outside session when it finds an attachable one" {
  source "$LIB"
  abtop_fixture "$(titled_session Projects-1 ABC-123)" 999999
  echo running >"$FAKE_PS_DIR/999999.lstart"
  run --separate-stderr cr_attach_lookup ABC-123
  [ "$output" = $'exact\tProjects-1' ]
  [ -z "$stderr" ]
  run --separate-stderr cr_attach_lookup abc
  [ "$output" = $'ambiguous\tProjects-1' ]
  [ -z "$stderr" ]
}

@test "--attach says that a session of exactly that title runs outside claude-remote" {
  # Not "Keine attachbare Session" below a list that shows it, and above all no --resume
  # command, which would start a second process on its conversation.
  attach_spy
  abtop_fixture "$(titled_session Projects-1 ABC-123)" 999999
  echo running >"$FAKE_PS_DIR/999999.lstart"
  printf '{"name":"API-Umbau","entrypoint":"cli"}' >"$CR_SESSIONS_DIR/999999.json"
  run claude-remote-pick --attach API-Umbau </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"API-Umbau #999999"* ]]
  [[ "$output" == *"Session „API-Umbau“ läuft ohne claude-remote und ist nicht attachbar."* ]]
  [[ "$output" != *"Keine attachbare Session"* ]]
  [[ "$output" != *"--resume"* ]]
  [ ! -e "$ATTACH_LOG" ]
  # only the whole name counts: anything else may still be an ended session
  run claude-remote-pick --attach API </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"Keine attachbare Session „API“"* ]]
  [[ "$output" == *"--resume 'API'"* ]]
}

@test "--attach keeps the --resume hint when only an outside session's project has that name" {
  # An untitled SDK job is shown by its project. That says nothing about an ended session
  # the user named the same, so the way to continue that one must stay.
  attach_spy
  abtop_fixture "$(titled_session Projects-1 ABC-123)" 999999
  echo running >"$FAKE_PS_DIR/999999.lstart"
  printf '{"entrypoint":"sdk-py"}' >"$CR_SESSIONS_DIR/999999.json"
  sed -i.bak 's/"project_name":"Projects"/"project_name":"warenkorb"/g' "$ABTOP_FIXTURE"
  run claude-remote-pick --attach warenkorb </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"warenkorb #999999"* ]]
  [[ "$output" == *"Keine attachbare Session „warenkorb“."* ]]
  [[ "$output" == *"--resume 'warenkorb'"* ]]
}

@test "--attach prefers attachable sessions over an outside one of the same name" {
  source "$LIB"
  one="$(titled_session Projects-1 ABC-123)"
  two="$(titled_session Projects-2 ABC-1234)"
  abtop_fixture "$one" "$two" 999999
  echo running >"$FAKE_PS_DIR/999999.lstart"
  printf '{"name":"ABC-123","entrypoint":"cli"}' >"$CR_SESSIONS_DIR/999999.json"
  [ "$(cr_attach_lookup ABC-123)" = $'exact\tProjects-1' ]
  # a partial match still opens the picker on its candidates
  printf '{"name":"BC-1","entrypoint":"cli"}' >"$CR_SESSIONS_DIR/999999.json"
  [ "$(cr_attach_lookup BC-1)" = $'ambiguous\tProjects-1\tProjects-2' ]
}

@test "cr_outside_titled compares a title as text, not as a number" {
  source "$LIB"
  outside() { printf 'N\t\t41\tproj\tIdle\t1\topus\tt\tsid\t%s\tSDK\n' "$1"; }
  outside 1000 | cr_outside_titled 1000
  run cr_outside_titled 1e3 < <(outside 1000)
  [ "$status" -ne 0 ]
}

@test "--attach never attaches the keychain anchor while abtop runs" {
  attach_spy
  cr_make_session _cr_anchor >/dev/null
  abtop_fixture "$(titled_session Projects-1 ABC-123)"
  run claude-remote-pick --attach _cr_anchor </dev/null
  [ "$status" -eq 1 ]
  [ ! -e "$ATTACH_LOG" ]
}

# How many lines of the numbered menu name <text>.
menu_count() { printf '%s\n' "$output" | command grep -c -- "$1" || true; }

@test "--attach opens the picker on just the candidates of a partial name" {
  two_sessions
  run claude-remote-pick --attach ABC <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"Claude-Sessions:"* ]]
  [ "$(menu_count ABC-123)" -eq 1 ]
  [ "$(menu_count ipad_drawing)" -eq 0 ]
  [ ! -e "$ATTACH_LOG" ]
}

@test "--attach narrows the first draw only; a refresh lists every session" {
  two_sessions
  run claude-remote-pick --attach ABC <<<$'r\nq'
  [ "$status" -eq 0 ]
  [ "$(menu_count ABC-123)" -eq 2 ]
  [ "$(menu_count ipad_drawing)" -eq 1 ]
}

@test "--attach shows every session when its candidates ended before the first draw" {
  # An abtop that sees ABC-123 for the lookup and only ipad_drawing from then on.
  attach_spy
  local sb ipad
  sb="$(titled_session Projects-1 ABC-123)"
  ipad="$(titled_session Projects-2 ipad_drawing)"
  abtop_fixture "$sb" "$ipad"
  cp "$ABTOP_FIXTURE" "${BATS_TEST_TMPDIR}/before.json"
  abtop_fixture "$ipad"
  CR_ABTOP="$(stub abtop-seq "n=\$(cat '${BATS_TEST_TMPDIR}/calls' 2>/dev/null || echo 0)
echo \$((n + 1)) >'${BATS_TEST_TMPDIR}/calls'
[ \"\$n\" -eq 0 ] && exec cat '${BATS_TEST_TMPDIR}/before.json'
exec cat '$ABTOP_FIXTURE'")"
  export CR_ABTOP
  run claude-remote-pick --attach ABC <<<q
  [ "$status" -eq 0 ]
  [ "$(menu_count ipad_drawing)" -eq 1 ]
}

@test "--attach finds a session by part of its tmux name" {
  two_sessions
  run claude-remote-pick --attach jects-2 <<<q
  [ "$status" -eq 0 ]
  [ "$(menu_count ipad_drawing)" -eq 1 ]
  [ "$(menu_count ABC-123)" -eq 0 ]
}

# fzf runs only when stdout is a terminal, so this drives the picker under `script`,
# which gives it a pty. The fzf stand-in keeps the lines of its first call and cancels.
@test "--attach narrows the fzf picker to the candidates as well" {
  two_sessions
  FZF_IN="${BATS_TEST_TMPDIR}/fzf-in"
  stub fzf "cat >'$FZF_IN'; exit 130" >/dev/null
  run script -q /dev/null claude-remote-pick --attach ABC </dev/null
  [ "$status" -eq 0 ]
  command grep -q 'ABC-123' "$FZF_IN"
  [ -z "$(command grep 'ipad_drawing' "$FZF_IN")" ]
  [ ! -e "$ATTACH_LOG" ]
}

@test "--attach without abtop still finds the exact tmux name" {
  attach_spy
  cr_make_session proj-1 >/dev/null
  unset ABTOP_FIXTURE # the abtop stub now fails
  run claude-remote-pick --attach proj-1 </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t proj-1" ]
  [[ "$output" == *"abtop nicht verfügbar"* ]]
}

@test "--attach without abtop opens the picker rather than reporting no session" {
  # Without titles a name may well belong to a running session the list cannot name.
  attach_spy
  cr_make_session proj-1 >/dev/null
  unset ABTOP_FIXTURE
  run claude-remote-pick --attach ABC-123 <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"Claude-Sessions:"* ]]
  [[ "$output" == *"proj-1"* ]]
  [[ "$output" != *"Keine attachbare Session"* ]]
  [ ! -e "$ATTACH_LOG" ]
}

@test "--attach never attaches the keychain anchor" {
  attach_spy
  cr_make_session proj-1 >/dev/null
  cr_make_session _cr_anchor >/dev/null
  unset ABTOP_FIXTURE # the fallback list is the one that would contain the anchor
  run claude-remote-pick --attach _cr_anchor <<<q
  [ "$status" -eq 0 ]
  [ ! -e "$ATTACH_LOG" ]
}
