#!/usr/bin/env bats
# Claude sessions running outside claude-remote (a plain terminal tab, an SDK job): no
# pane of ours carries their pid, so they cannot be attached. They are listed by name as
# text (on stderr, or among the menu's other text), never as a choice.
bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() {
  cr_setup
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
}
teardown() { cr_teardown; }

# alive <pid> [<start>]: make the ps stub answer for <pid>, as ps does for a running process.
alive() { printf '%s\n' "${2:-Tue Dec 15 09:00:00 2026}" >"$FAKE_PS_DIR/$1.lstart"; }

# session_file <pid> <json>: what Claude Code records about the running process <pid>.
session_file() {
  alive "$1"
  printf '%s' "$2" >"$CR_SESSIONS_DIR/$1.json"
}

# outside_row <pid> <project> <status> <ctx> <model> [<title> <origin>]: an N row as
# cr_join emits it (task and session_id filled, to show that neither is displayed), with
# the two columns cr_resolve_titles appends when they are given.
outside_row() {
  printf 'N\t\t%s\t%s\t%s\t%s\t%s\tsome-task\tsid-guess' "$1" "$2" "$3" "$4" "$5"
  [ "$#" -le 5 ] || printf '\t%s\t%s' "$6" "$7"
  printf '\n'
}

# --- cr_outside_label: name and origin from the process' own session file -------------

@test "cr_outside_label: a terminal session has its name and Terminal" {
  session_file 41 '{"sessionId":"S","kind":"interactive","name":"API-Umbau","entrypoint":"cli"}'
  run cr_outside_label 41
  [ "$status" -eq 0 ]
  [ "$output" = $'API-Umbau\tTerminal' ]
}

@test "cr_outside_label: every sdk entrypoint is SDK, and a missing name stays empty" {
  for ep in sdk-py sdk-ts sdk-cli; do
    session_file 41 "{\"sessionId\":\"S\",\"kind\":\"interactive\",\"entrypoint\":\"$ep\"}"
    run cr_outside_label 41
    [ "$output" = $'\tSDK' ]
  done
}

@test "cr_outside_label: an entrypoint it has no word for is shown as it is" {
  session_file 41 '{"sessionId":"S","name":"n","entrypoint":"claude-desktop"}'
  run cr_outside_label 41
  [ "$output" = $'n\tclaude-desktop' ]
}

@test "cr_outside_label: a name Claude Code derived from the directory is no title" {
  # An untitled session gets one like "shop-5f"; abtop's project says it better.
  session_file 41 '{"name":"shop-5f","nameSource":"derived","entrypoint":"sdk-cli"}'
  run cr_outside_label 41
  [ "$output" = $'\tSDK' ]
  session_file 41 '{"name":"Warenkorb","nameSource":"auto","entrypoint":"cli"}'
  run cr_outside_label 41
  [ "$output" = $'Warenkorb\tTerminal' ]
}

@test "cr_outside_label: returns 1 for a process that has ended" {
  run cr_outside_label 41
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  # also while its session file is still there
  printf '{"name":"n","entrypoint":"cli"}' >"$CR_SESSIONS_DIR/41.json"
  run cr_outside_label 41
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "cr_outside_label: a ps that fails does not pass for an ended process" {
  # Dropping the row then would hide a running session without a word.
  CR_PS="$BATS_TEST_TMPDIR/no-such-ps"
  run cr_outside_label "$$"
  [ "$status" -eq 0 ]
  [ "$output" = $'\t—' ]
}

@test "cr_outside_label: no readable session file gives no name and a dash" {
  alive 41
  run cr_outside_label 41
  [ "$status" -eq 0 ]
  [ "$output" = $'\t—' ]
  session_file 41 'not json'
  run cr_outside_label 41
  [ "$status" -eq 0 ]
  [ "$output" = $'\t—' ]
  session_file 41 '{"sessionId":"S"}'
  run cr_outside_label 41
  [ "$output" = $'\t—' ]
}

@test "cr_outside_label: a file left by an earlier process of that pid names nothing" {
  session_file 41 '{"name":"fremd","entrypoint":"cli","procStart":"Mon Nov 16 19:56:19 2026"}'
  alive 41 "Tue Nov 17 08:00:00 2026"
  run cr_outside_label 41
  [ "$output" = $'\t—' ]
  alive 41 "Mon Nov 16 19:56:19 2026"
  run cr_outside_label 41
  [ "$output" = $'fremd\tTerminal' ]
}

@test "cr_outside_label: a process that ends while its file is read is noticed" {
  # So ps has to be asked after the file. 999999 is above every real pid on macOS, so
  # `kill -0` cannot find a process there either.
  session_file 999999 '{"name":"n","entrypoint":"sdk-py"}'
  stub jq "\"$(command -v jq)\" \"\$@\"; rc=\$?; rm -f '$FAKE_PS_DIR/999999.lstart'; exit \$rc" >/dev/null
  run cr_outside_label 999999
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# --- cr_resolve_titles ----------------------------------------------------------------

@test "cr_resolve_titles extends an N row by its name and origin" {
  session_file 41 '{"name":"API-Umbau","entrypoint":"cli"}'
  run cr_resolve_titles < <(outside_row 41 proj Idle 12 opus)
  [ "$status" -eq 0 ]
  [ "$output" = "$(outside_row 41 proj Idle 12 opus API-Umbau Terminal)" ]
}

@test "cr_resolve_titles never names an N row from abtop's guessed session id" {
  # The transcript of sid-guess belongs to whichever session wrote last in that
  # directory; the session file is keyed by the pid itself.
  mkdir -p "$CR_PROJECTS_DIR/-x"
  alive 41
  printf '{"type":"custom-title","customTitle":"fremd"}\n' >"$CR_PROJECTS_DIR/-x/sid-guess.jsonl"
  run cr_resolve_titles < <(outside_row 41 proj Idle 12 opus)
  [ "$output" = "$(outside_row 41 proj Idle 12 opus '' —)" ]
}

@test "cr_resolve_titles drops an N row whose process has ended" {
  # abtop takes a second or more to answer, long enough for a short SDK job to end.
  session_file 41 '{"entrypoint":"sdk-py"}'
  run cr_resolve_titles < <(
    outside_row 40 ended Idle 12 opus
    outside_row 41 proj Idle 12 opus
  )
  [ "$status" -eq 0 ]
  [ "$output" = "$(outside_row 41 proj Idle 12 opus '' SDK)" ]
}

# --- cr_footnote ----------------------------------------------------------------------

@test "cr_footnote lists each N row with name, pid, ctx, model and origin" {
  run cr_footnote < <(
    # wider than any N row, so a name column sized by it would show
    printf 'S\tcr-7\t7\tcr\tIdle\t49\topus\ttask\tsid\tein-viel-längerer-name\n'
    outside_row 41 proj Idle 12 claude-opus-5-5 API-Umbau Terminal
    outside_row 42 jobs Thinking 0 - '' SDK
  )
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "Ohne claude-remote (nicht attachbar):" ]
  [ "${lines[1]}" = "  ○ API-Umbau #41  12% opus   Terminal" ]
  # no title: abtop's project names it, and the dash does not shift the origin
  [ "${lines[2]}" = "  ► jobs #42        0% —      SDK" ]
}

@test "cr_footnote colours its rows like the menu and keeps them aligned" {
  export CR_COLOR=1
  run cr_footnote < <(
    outside_row 41 proj Thinking 12 opus API-Umbau Terminal
    outside_row 4242 jobs Idle 85 - '' SDK
  )
  [ "${lines[1]}" = $'  \033[32m►\033[0m API-Umbau \033[2m#41\033[0m \033[32m 12%\033[0m opus   Terminal' ]
  [ "${lines[2]}" = $'  ○\033[0m jobs \033[2m#4242\033[0m    \033[31m 85%\033[0m —      SDK' ]
}

@test "cr_footnote prints nothing without an N row" {
  run cr_footnote < <(printf 'S\tcr-7\t7\tcr\tIdle\t49\topus\ttask\tsid\ttitle\n')
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run cr_footnote </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "cr_footnote leaves no session out, however many there are" {
  run cr_footnote < <(for i in $(seq 101 130); do outside_row "$i" "p$i" Idle 1 opus '' SDK; done)
  [ "${#lines[@]}" -eq 31 ]
  [[ "${lines[30]}" == *"p130 #130"* ]]
}

@test "cr_footnote takes the remark behind its heading from the caller" {
  run cr_footnote "nicht gespeichert" < <(outside_row 41 proj Idle 12 opus '' SDK)
  [ "${lines[0]}" = "Ohne claude-remote (nicht gespeichert):" ]
}

# --- the rows around them -------------------------------------------------------------

@test "cr_format_rows prints no N row: those are no choice" {
  run cr_format_rows < <(outside_row 41 proj Idle 12 opus API-Umbau Terminal)
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "cr_session_names ignores N rows, so --attach cannot pick one" {
  run cr_session_names < <(outside_row 41 proj Idle 12 opus API-Umbau Terminal)
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- the list in fzf: header while it is short, a scrollable pane once it is long -------

# outside_list <n>: what cr_footnote prints for <n> sessions, i.e. n + 1 lines.
outside_list() {
  echo 'Ohne claude-remote (nicht attachbar):'
  local i
  for i in $(seq 1 "$1"); do echo "  ○ job-$i #$((1000 + i))   0% —      SDK"; done
}

# fzf_spy: an fzf that records its arguments and the list handed to the pane.
fzf_spy() {
  stub fzf "printf '%s\n' \"\$@\" >'$BATS_TEST_TMPDIR/fzf-args'
printf '%s\n' \"\${CR_FZF_OUTSIDE:-}\" >'$BATS_TEST_TMPDIR/fzf-pane'
cat >/dev/null
exit 130" >/dev/null
}

@test "cr_pick_fzf: a list of up to a third of the screen goes whole into the header" {
  fzf_spy
  cr_term_rows() { echo 24; }
  run cr_pick_fzf "$(outside_list 7)" $'s\td'
  [ "$output" = __QUIT__ ]
  grep -qx 'Ohne claude-remote (nicht attachbar):' "$BATS_TEST_TMPDIR/fzf-args"
  [ "$(grep -c '^  ○ job-' "$BATS_TEST_TMPDIR/fzf-args")" -eq 7 ]
  run grep -e '--preview' "$BATS_TEST_TMPDIR/fzf-args"
  [ "$status" -ne 0 ]
}

@test "cr_pick_fzf: a longer list goes whole into the pane and leaves the header" {
  fzf_spy
  cr_term_rows() { echo 24; }
  run cr_pick_fzf "$(outside_list 8)" $'s\td'
  [ "$output" = __QUIT__ ]
  grep -q -e '^--preview=' "$BATS_TEST_TMPDIR/fzf-args"
  grep -q -e '^--header=claude-remote — Enter: attach' "$BATS_TEST_TMPDIR/fzf-args"
  run grep -e 'job-' "$BATS_TEST_TMPDIR/fzf-args"
  [ "$status" -ne 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/fzf-pane")" = "$(outside_list 8)" ]
}

# rows_in_pane <height>: what cr_term_rows answers inside a tmux pane of that height. A
# pane, because it asks /dev/tty, which a test run need not have: it would then answer 24
# whatever the terminal, or a stubbed stty, says.
rows_in_pane() {
  rm -f "$BATS_TEST_TMPDIR/rows"
  $CR_TMUX new-session -d -s rows -x 80 -y "$1" \
    "exec /bin/bash -c '. \"$REPO_ROOT/lib/claude-remote-lib.sh\"; cr_term_rows >\"$BATS_TEST_TMPDIR/rows\"; sleep 30'"
  cr_await 10 test -s "$BATS_TEST_TMPDIR/rows"
  # nothing is answered should tmux not have given the pane that height
  [ "$($CR_TMUX display-message -p -t rows '#{pane_height}')" = "$1" ] && cat "$BATS_TEST_TMPDIR/rows"
  $CR_TMUX kill-session -t rows
}

@test "cr_pick_fzf opens without delay on a long list in macOS' own bash" {
  # bash 3.2, which the iPad's forced command gets, takes 9.5 s for a \${list//pattern/}
  # on these 60 rows, and the picker would stand still for that long on every redraw.
  fzf_spy
  CR_COLOR=1 cr_footnote < <(for i in $(seq 101 160); do
    outside_row "$i" proj Thinking 12 opus "Ein ziemlich langer Session-Titel Nummer $i" SDK
  done) >"$BATS_TEST_TMPDIR/list"
  SECONDS=0
  run /bin/bash -c '. "$1"; cr_pick_fzf "$(cat "$2")" x' _ "$REPO_ROOT/lib/claude-remote-lib.sh" "$BATS_TEST_TMPDIR/list"
  [ "$SECONDS" -lt 5 ]
  [ "$output" = __QUIT__ ]
  [ "$(grep -c 'Session-Titel' "$BATS_TEST_TMPDIR/fzf-pane")" -eq 60 ]
}

@test "cr_term_rows answers the height of the terminal" {
  $CR_TMUX new-session -d -s keep \; set-option -g status off
  [ "$(rows_in_pane 40)" = 40 ]
  [ "$(rows_in_pane 13)" = 13 ]
}

@test "cr_term_rows answers 24 when the terminal does not say" {
  $CR_TMUX new-session -d -s keep \; set-option -g status off
  for answer in "echo 0 0" "echo" "echo unknown" "exit 1"; do
    stub stty "$answer" >/dev/null
    [ "$(rows_in_pane 40)" = 24 ]
  done
}

@test "real fzf: many outside sessions leave every entry visible and can be paged through" {
  # What only fzf itself can show: in the header, 25 of them pushed every session off a
  # 24-row screen while Enter still attached to the invisible one, and five were cut.
  command -v fzf >/dev/null || skip "fzf not installed"
  outside_list 25 >"$BATS_TEST_TMPDIR/list"
  cat >"$BATS_TEST_TMPDIR/ui" <<SH
#!/bin/bash
set -u
export SHELL=/usr/bin/false # fzf runs the pane's command through it unless told otherwise
. '$REPO_ROOT/lib/claude-remote-lib.sh'
cr_pick_fzf "\$(cat '$BATS_TEST_TMPDIR/list')" \$'live-1\tlive-eins' \$'live-2\tlive-zwei' >'$BATS_TEST_TMPDIR/picked'
sleep 30
SH
  chmod +x "$BATS_TEST_TMPDIR/ui"
  $CR_TMUX new-session -d -s ui -x 80 -y 24 "exec /bin/bash '$BATS_TEST_TMPDIR/ui'"
  screen() { $CR_TMUX capture-pane -p -t ui; }
  shows() { screen | grep -qF -- "$1"; }
  cr_await 10 shows '#1001'
  shows live-eins
  shows live-zwei
  shows '＋ neue Session'
  shows 'Ohne claude-remote (nicht attachbar):'
  run shows '#1025'
  [ "$status" -ne 0 ]
  # Every single one comes up on the way down and again on the way up: a page as high as
  # the pane would skip one each time, because the fixed heading takes a line of it.
  page_until() { # <key> <text>: press <key> until <text> shows, noting what was on screen
    local before _
    screen >"$BATS_TEST_TMPDIR/seen"
    for _ in $(seq 1 30); do
      shows "$2" && return 0
      before="$(screen)"
      $CR_TMUX send-keys -t ui "$1"
      changed() { [ "$(screen)" != "$before" ]; }
      cr_await 10 changed
      screen >>"$BATS_TEST_TMPDIR/seen"
    done
    return 1
  }
  seen() { grep -o '#10[0-9][0-9]' "$BATS_TEST_TMPDIR/seen" | sort -u | wc -l; }
  page_until C-f '#1025'
  [ "$(seen)" -eq 25 ]
  shows 'Ohne claude-remote (nicht attachbar):'
  shows live-eins
  page_until C-b '#1001'
  [ "$(seen)" -eq 25 ]
  $CR_TMUX send-keys -t ui Down Enter
  cr_await 10 test -s "$BATS_TEST_TMPDIR/picked"
  [ "$(cat "$BATS_TEST_TMPDIR/picked")" = live-2 ]
}

@test "--list with only outside sessions: nothing on stdout, the list on stderr" {
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/abtop.json"
  echo '{ "sessions": [ { "agent_cli":"claude","pid":999999,"project_name":"draussen","status":"Idle","model":"opus" } ] }' >"$ABTOP_FIXTURE"
  alive 999999
  run --separate-stderr env -u TMUX claude-remote-pick --list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"draussen #999999"* ]]
}

@test "the numbered menu shows an outside session without a number" {
  # One attachable session is entry 1, so "neue Session" must be 2, not 3.
  pid="$(cr_make_session live)"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/abtop.json"
  cat >"$ABTOP_FIXTURE" <<JSON
{ "sessions": [
  { "agent_cli":"claude","pid":${pid},"project_name":"liveproj","status":"Idle","model":"opus","context_percent":5 },
  { "agent_cli":"claude","pid":999999,"project_name":"draussen","status":"Idle","model":"opus","context_percent":3 }
] }
JSON
  session_file 999999 '{"entrypoint":"sdk-py"}'
  run env -u TMUX claude-remote-pick <<<q
  [ "$status" -eq 0 ]
  plain="$(sed $'s/\033\\[[0-9;]*m//g' <<<"$output")"
  grep -qE '^ +1\) . liveproj #' <<<"$plain"
  grep -qE '^  . draussen #999999 +3% opus +SDK$' <<<"$plain"
  grep -qE '^ +2\) ＋ neue Session' <<<"$plain"
}
