bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

# The picker's loop, driven through the numbered menu (stdout is no terminal under `run`):
# what each choice does, as opposed to which token a choice yields (pick.bats). one_session
# is entry 1, so "neue Session" is entry 2. Every here-string ends in q, and every read
# takes EOF for "no" or quit, so a run cannot hang.

setup() {
  cr_setup
  export CR_NEW_DIR="$BATS_TEST_TMPDIR/projects-root"
  mkdir -p "$CR_NEW_DIR/vorhanden"
}
teardown() { cr_teardown; }

sessions() { $CR_TMUX list-sessions -F '#{session_name}' | LC_ALL=C sort; }
# start_dir <prefix>: where the claude of session <prefix>-<pid> runs.
start_dir() { $CR_TMUX list-panes -a -F '#{session_name} #{pane_current_path}' | sed -n "s/^$1-[0-9]* //p"; }
# How often the menu was drawn. `read -p` shows its question only on a terminal, so this
# is what tells that one was asked: its answer is then not read as a choice of the menu.
menus_drawn() { grep -c 'Claude-Sessions:' <<<"$output"; }

# --- a new session ---------------------------------------------------------------------

@test "menu: a new session starts in the project of that name and is attached" {
  one_session
  run claude-remote-pick <<<$'2\nvorhanden\nq'
  [ "$status" -eq 0 ]
  [ "$(start_dir vorhanden)" = "$(cd "$CR_NEW_DIR/vorhanden" && pwd -P)" ]
  [[ "$(cat "$ATTACH_LOG")" =~ ^attach\ -t\ vorhanden-[0-9]+$ ]]
  [ "$(menus_drawn)" -eq 2 ]
}

@test "menu: a new session with no directory given starts in CR_NEW_DIR" {
  one_session
  run claude-remote-pick <<<$'2\n\nq'
  [ "$status" -eq 0 ]
  [ "$(start_dir projects-root)" = "$(cd "$CR_NEW_DIR" && pwd -P)" ]
}

@test "menu: a missing project is created only after a yes" {
  one_session
  for answer in n ""; do
    run claude-remote-pick <<<$'2\nneu\n'"$answer"$'\nq'
    [ "$status" -eq 0 ]
    [ "$(menus_drawn)" -eq 2 ]
    [ ! -e "$CR_NEW_DIR/neu" ]
    [ "$(sessions)" = "Projects-1" ]
  done
  run claude-remote-pick <<<$'2\nneu\nj\nq'
  [ "$status" -eq 0 ]
  [ "$(start_dir neu)" = "$(cd "$CR_NEW_DIR/neu" && pwd -P)" ]
}

@test "menu: a mistyped path is refused, not created" {
  one_session
  run claude-remote-pick <<<$'2\n'"$BATS_TEST_TMPDIR/gibt/es/nicht"$'\nq'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Kein Verzeichnis: $BATS_TEST_TMPDIR/gibt/es/nicht"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/gibt" ]
  [ "$(sessions)" = "Projects-1" ]
  [ "$(menus_drawn)" -eq 2 ]
}

# --- ending a session ------------------------------------------------------------------

@test "menu: a session is ended only after a yes" {
  one_session
  cr_make_session bleibt >/dev/null
  for answer in n "" x; do
    run claude-remote-pick <<<$'k1\n'"$answer"$'\nq'
    [ "$status" -eq 0 ]
    [ "$(sessions)" = $'Projects-1\nbleibt' ]
    [ "$(menus_drawn)" -eq 2 ]
  done
  # No answer at all (the SSH connection drops at the question) is no yes either.
  run claude-remote-pick <<<k1
  [ "$status" -eq 0 ]
  [ "$(sessions)" = $'Projects-1\nbleibt' ]
  run claude-remote-pick <<<$'k1\nj\nq'
  [ "$status" -eq 0 ]
  [ "$(sessions)" = "bleibt" ]
  [ "$(menus_drawn)" -eq 2 ]
}

@test "menu: k with the number of no session asks nothing and ends nothing" {
  # 2 is the new session, 9 nothing at all.
  one_session
  run claude-remote-pick <<<$'k2\nk9\nq'
  [ "$status" -eq 0 ]
  [ "$(sessions)" = "Projects-1" ]
  [ "$(menus_drawn)" -eq 3 ]
}

# --- the two streams of --list and the menu --------------------------------------------

@test "menu: the sessions outside claude-remote stand below the entries" {
  one_session
  printf '%s\n' 'Tue Dec 15 08:00:00 2026' >"$FAKE_PS_DIR/999999.lstart"
  jq '.sessions += [.sessions[0] | .pid = 999999 | .project_name = "draussen"]' "$ABTOP_FIXTURE" >"$BATS_TEST_TMPDIR/two.json"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/two.json"
  run claude-remote-pick <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABC-123"*"Ohne claude-remote (nicht attachbar):"*"draussen"*"neue Session"* ]]
  run --separate-stderr claude-remote --list
  [ "$(cut -f1 <<<"$output")" = "Projects-1" ]
  [[ "$stderr" == "Ohne claude-remote (nicht attachbar):"*"draussen"* ]]
}
