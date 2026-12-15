bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

# The picker's loop, driven through the numbered menu (stdout is no terminal under `run`):
# what a choice does, as opposed to which token it yields (pick.bats); the restart is in
# restart_confirm.bats. one_session is entry 1, so "neue Session" is entry 2. Every read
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
  [[ "$(cat "$ATTACH_LOG")" =~ ^attach\ -t\ =vorhanden-[0-9]+$ ]]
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

@test "the question before a session is ended names it as the list does" {
  # The list with abtop's details shows the title, not the tmux name.
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  one_session
  cr_make_session ohne-titel >/dev/null
  [ "$(cr_plain_label Projects-1)" = 'ABC-123 (Projects-1)' ]
  [ "$(cr_plain_label ohne-titel)" = 'ohne-titel' ]
  [ "$(cr_plain_label gibt-es-nicht)" = 'gibt-es-nicht' ]
}

# --- no file can be created, e.g. the disk is full --------------------------------------

# no_files <command…>: run it, and all it starts, with every creation of a file denied.
# Under macOS' bash 3.2 that also fails each here-string, for which it writes a temporary
# file; it is the bash an SSH forced command's minimal PATH finds.
no_files() { sandbox-exec -p '(version 1)(allow default)(deny file-write-create)' "$@"; }

need_sandbox() {
  no_files /usr/bin/true 2>/dev/null || skip "sandbox-exec not usable here"
  [ -x /bin/bash ] || skip "no /bin/bash"
  # The premise: here neither mktemp nor a here-string of bash 3.2 works. Otherwise the
  # tests below would pass for nothing.
  run no_files /bin/bash -c 'mktemp -d'
  [ "$status" -ne 0 ]
  run no_files /bin/bash -c 'cat <<<x'
  [ "$status" -ne 0 ]
}

@test "menu: with no file to be created it still lists the sessions and attaches" {
  need_sandbox
  one_session
  : >"$ATTACH_LOG" # appending to an existing file stays allowed
  export CR_EXIT_DIR="$BATS_TEST_TMPDIR/exit"
  mkdir -p "$CR_EXIT_DIR"
  run no_files /bin/bash "$REPO_ROOT/bin/claude-remote-pick" <<<$'1\nq'
  [ "$status" -eq 0 ]
  [ "$(grep -c 'ABC-123' <<<"$output")" -eq 2 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t =Projects-1" ]
  [[ "$output" != *"temp"* ]]
}

@test "menu: with no file to be created an undecided --attach still narrows the list" {
  need_sandbox
  one_session
  jq --argjson pid "$(cr_make_session andere-2)" '.sessions += [.sessions[0] | .pid = $pid | .project_name = "andere"]' \
    "$ABTOP_FIXTURE" >"$BATS_TEST_TMPDIR/two.json"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/two.json"
  run no_files /bin/bash "$REPO_ROOT/bin/claude-remote" --attach abc <<<$'r\nq'
  [ "$status" -eq 0 ]
  [ "$(grep -c 'ABC-123' <<<"$output")" -eq 2 ]
  [ "$(grep -c 'andere' <<<"$output")" -eq 1 ] # only after the refresh
}

@test "menu: with no file to be created the new session's directory is still read" {
  need_sandbox
  one_session
  run no_files /bin/bash "$REPO_ROOT/bin/claude-remote-pick" <<<$'2\n/gibt/es/nicht\nq'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Kein Verzeichnis: /gibt/es/nicht"* ]]
}

@test "cr_pick_fzf: with no file to be created the choice still arrives" {
  need_sandbox
  pick() { no_files /bin/bash -c '. "$1"; cr_pick_fzf "" $'"'s-1\\tSession eins'"'' _ "$REPO_ROOT/lib/claude-remote-lib.sh"; }
  stub fzf 'cat >/dev/null; printf "\ns-1\tSession eins\n"' >/dev/null
  run pick
  [ "$output" = "s-1" ]
  stub fzf 'cat >/dev/null; printf "ctrl-x\ns-1\tSession eins\n"' >/dev/null
  run pick
  [ "$output" = $'__KILL__\ts-1' ]
  stub fzf 'cat >/dev/null; printf "ctrl-r\n"' >/dev/null
  run pick
  [ "$output" = "__RELOAD__" ]
  stub fzf 'cat >/dev/null; exit 130' >/dev/null
  run pick
  [ "$output" = "__QUIT__" ]
}

# --- what goes wrong while the list is made is said in the menu ------------------------

@test "menu: an error while the list is made stands in the footnote, where fzf shows it" {
  # On the terminal it would be covered by fzf, and the list come up empty without a word.
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  one_session
  real_awk="$(command -v awk)"
  cr_read_menu
  [[ "$CR_MENU" == *"ABC-123"* ]]
  [ -z "$CR_FOOTNOTE" ]
  # A string of each program that makes the entries: cr_join's, then cr_format_rows'.
  for program in panefile shortmodel; do
    stub awk "case \"\$*\" in *$program*) echo 'awk: kein Speicher' >&2; exit 2 ;; esac
exec '$real_awk' \"\$@\"" >/dev/null
    hash -r
    cr_read_menu 2>"$BATS_TEST_TMPDIR/terminal"
    [ -z "$CR_MENU" ]
    [[ "$CR_FOOTNOTE" == *"awk: kein Speicher"* ]]
    [ ! -s "$BATS_TEST_TMPDIR/terminal" ]
  done
}

@test "cr_read_menu_at_once speaks of details to come, cr_read_menu does not" {
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  one_session
  export CR_ABTOP="$(stub abtop-asked "echo x >'$BATS_TEST_TMPDIR/asked'; exit 1")"
  cr_read_menu_at_once
  [ "$CR_MENU" = "Projects-1	ABC-123 (Projects-1)" ]
  [ -n "$CR_PENDING" ]
  [ ! -e "$BATS_TEST_TMPDIR/asked" ]
  cr_read_menu
  [ -z "$CR_PENDING" ]
  [ -e "$BATS_TEST_TMPDIR/asked" ]
}

@test "menu: a flood of errors swallows no entry" {
  # Written while the entries are, a full buffer ended in the middle of a line, and the next
  # entry was glued to it.
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  cr_session_rows() {
    for i in $(seq 1 400); do echo "err $i ........................................................" >&2; done
    for i in $(seq 1 400); do printf 'S\ts-%s\t%s\tp\tWaiting\t5\topus\tt\tsid\tTitel %s\n' "$i" "$i" "$i"; done
  }
  cr_read_menu
  [ "$(grep -c '^s-[0-9]*	' <<<"$CR_MENU")" -eq 400 ]
  [ "$(grep -c '^err [0-9]* [.]*$' <<<"$CR_FOOTNOTE")" -eq 400 ]
}

@test "menu: what jq says about an unusable abtop report stands in the footnote" {
  one_session
  export CR_ABTOP="$(stub abtop-odd 'echo "{}"')"
  run claude-remote-pick <<<q
  [[ "$output" == *"Claude-Sessions:"*"abtop nicht verfügbar"* ]]
  [[ "$output" == *"Claude-Sessions:"*"jq: error"* ]]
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

# --- the anchor is missing -------------------------------------------------------------

start_anchor() { $CR_TMUX new-session -d -s _cr_anchor; }
# The warning as --list prints it on stderr; one_session's server has no anchor.
warning() {
  run --separate-stderr claude-remote --list
  [ "$status" -eq 0 ]
  printf '%s\n' "$stderr"
}

@test "menu and --list warn while the server runs without the anchor, and name the way out" {
  one_session
  agent_installed
  run claude-remote-pick <<<q
  [ "$status" -eq 0 ]
  # Above the entries, where it is read before one is chosen.
  [[ "$output" == *"Anchor fehlt"*"Ctrl-T (oder s)"*"claude-remote --restart"*"ABC-123"* ]]
  run --separate-stderr claude-remote --list
  [ "$status" -eq 0 ]
  [ "$(cut -f1 <<<"$output")" = "Projects-1" ]
  [[ "$stderr" == *"Anchor fehlt"*"claude-remote --restart"* ]]
}

@test "the warning recommends the restart where the agent runs without an app, too" {
  one_session
  agent_installed loaded script
  [[ "$(warning)" == *"claude-remote --restart"* ]]
}

@test "the warning recommends no restart that would end every session for nothing" {
  # The restart stops the server first; without an app that works, or an agent that is
  # loaded, none comes back. install.sh repairs both.
  one_session
  for state in "loaded no-app" "unloaded app" "unloaded no-app" "loaded script-fails"; do
    rm -f "$FAKE_PS_DIR/4711.args"
    export CR_PGREP=true
    # shellcheck disable=SC2086 # two words
    agent_installed $state
    warned="$(warning)"
    [[ "$warned" == *"Anchor fehlt"*"install.sh"* ]]
    [[ "$warned" != *"--restart"* ]]
    [[ "$warned" != *"Ctrl-T"* ]]
  done
  # The old supervisor outlives its app, but could not be started again.
  agent_installed loaded app
  rmdir "$BATS_TEST_TMPDIR/ClaudeRemoteAnchor.app"
  warned="$(warning)"
  [[ "$warned" == *"Anchor fehlt"*"install.sh"* ]]
  [[ "$warned" != *"--restart"* ]]
}

@test "the warning says to log in at the Mac first while nobody is" {
  # An iPad after a Mac restart. Whether the anchor can come up shows only after the login,
  # so even with a server already there no restart is promised, only another look.
  agent_installed logged-out no-app
  warned="$(warning)"
  [[ "$warned" == *"am Mac angemeldet"*"keine neue Session starten"* ]]
  [[ "$warned" != *"--restart"* ]]
  one_session
  warned="$(warning)"
  [[ "$warned" == *"am Mac angemeldet"*"Danach"*"Ctrl-R (oder r)"* ]]
  [[ "$warned" != *"--restart"* ]]
}

@test "the warning says to wait, and to start no session, while the anchor still comes up" {
  # A session started now would create the server, and the anchor only comes while none runs.
  agent_installed loaded no-app
  run claude-remote-pick <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"läuft noch nicht"*"Ctrl-R (oder r)"*"keine neue Session starten"*"install.sh"* ]]
  [[ "$output" != *"--restart"* ]]
  run $CR_TMUX has-session
  [ "$status" -eq 1 ] # asking started none
}

@test "the warning does not blame the anchor when tmux itself fails" {
  one_session
  agent_installed
  start_anchor
  real="$CR_TMUX"
  export CR_TMUX="$(stub tmux-denied 'echo "error connecting to /tmp/x (Operation not permitted)" >&2; exit 1')"
  warned="$(warning)"
  [[ "$warned" == *"tmux antwortet nicht"*"Operation not permitted"* ]]
  [[ "$warned" != *"Anchor"* ]]
  # A missing tmux is named, at the start of the line: bash's own message has the path of
  # the library in front, and fzf would cut the reason off.
  export CR_TMUX=/nicht/da/tmux
  warned="$(warning)"
  [[ "$warned" == *$'\n'"/nicht/da/tmux nicht gefunden"* ]]
  [[ "$warned" != *"Anchor"* ]]
  export CR_TMUX="$real"
}

@test "the warning knows a server that died without cleaning up from a tmux that fails" {
  # Its socket is still there, and tmux words that differently from a missing one.
  agent_installed
  cr_make_session s >/dev/null
  kill -9 "$($CR_TMUX display-message -p '#{pid}')"
  gone() { ! cr_socket_live "$CR_SOCKET_FILE"; }
  cr_await 5 gone
  [ -S "$CR_SOCKET_FILE" ]
  [[ "$(warning)" == *"läuft noch nicht"* ]]
}

@test "inside a foreign tmux the warning is about the server the restart acts on" {
  # Production shape: without -L, tmux follows $TMUX. Asking the foreign server would send
  # the user to restart a healthy claude-remote server, and warn again afterwards.
  cr_prod_setup
  local prod="tmux -f /dev/null" foreign="tmux -f /dev/null -L foreign_$$" fsock
  $prod new-session -d -s _cr_anchor
  cr_prod_fence $prod
  $foreign new-session -d -s keep
  cr_prod_fence $foreign
  fsock="$($foreign display-message -p '#{socket_path}')"
  agent_installed
  run --separate-stderr env TMUX="$fsock,1,0" CR_TMUX="$prod" claude-remote --list
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"Anchor"* ]]
  # And the other way round: an anchor on the foreign server helps nobody.
  $prod new-session -d -s arbeit
  $prod kill-session -t "=_cr_anchor"
  $foreign new-session -d -s _cr_anchor
  run --separate-stderr env TMUX="$fsock,1,0" CR_TMUX="$prod" claude-remote --list
  [[ "$stderr" == *"Anchor fehlt"* ]]
}

@test "menu: the warning is gone with the next draw once the anchor is there" {
  one_session
  agent_installed
  # The anchor comes up while the first menu is on screen: the first `r` is read after it.
  {
    sleep 4
    start_anchor
    printf 'r\nq\n'
  } | claude-remote-pick >"$BATS_TEST_TMPDIR/out" 2>&1
  output="$(cat "$BATS_TEST_TMPDIR/out")"
  [ "$(menus_drawn)" -eq 2 ]
  [ "$(grep -c 'Anchor fehlt' <<<"$output")" -eq 1 ]
}

@test "menu: the warning is as fresh as the list, not older than abtop's slow answer" {
  one_session
  agent_installed
  CR_ABTOP="$(stub abtop-late "tmux -f /dev/null -L '$CR_SOCKET' new-session -d -s _cr_anchor 2>/dev/null
exec '$CR_ABTOP' \"\$@\"")"
  export CR_ABTOP
  run claude-remote-pick <<<q
  [[ "$output" == *"ABC-123"* ]]
  [[ "$output" != *"Anchor"* ]]
}

@test "menu and --list say nothing while the anchor runs" {
  one_session
  agent_installed
  start_anchor
  run claude-remote-pick <<<q
  [[ "$output" == *"ABC-123"* ]]
  [[ "$output" != *"Anchor"* ]]
  run --separate-stderr claude-remote --list
  [ -z "$stderr" ]
}

@test "menu: a session merely prefixed by the anchor's name is not the anchor" {
  one_session
  agent_installed
  $CR_TMUX new-session -d -s _cr_anchor2
  run claude-remote-pick <<<q
  [[ "$output" == *"Anchor fehlt"* ]]
}

@test "menu: without an installed anchor agent nothing warns" {
  one_session
  run claude-remote-pick <<<q
  [[ "$output" == *"ABC-123"* ]]
  [[ "$output" != *"Anchor"* ]]
}

@test "every line of the anchor warning stays whole in fzf on an 80-column terminal" {
  # fzf shows 77 columns of a header line there and cuts a longer one (measured with 0.76).
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  checked=0
  for server in none running; do
    [ "$server" = none ] || cr_make_session s >/dev/null
    for state in "loaded app" "loaded no-app" "unloaded app" "logged-out app"; do
      export CR_PGREP=true
      # shellcheck disable=SC2086 # two words
      agent_installed $state
      run cr_anchor_warning
      [ "${#lines[@]}" -ge 2 ]
      for line in "${lines[@]}"; do
        [ "${#line}" -le 77 ] || { echo "${#line}: $line" >&2; return 1; }
        checked=$((checked + 1))
      done
    done
  done
  [ "$checked" -ge 16 ]
}

@test "cr_pick_fzf: the warning stays in the header when the outside list moves to the pane" {
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  stub fzf "printf '%s\n' \"\$@\" >'$BATS_TEST_TMPDIR/fzf-args'
printf '%s\n' \"\${CR_FZF_OUTSIDE:-}\" >'$BATS_TEST_TMPDIR/fzf-pane'
cat >/dev/null
exit 130" >/dev/null
  stub stty 'echo 24 80' >/dev/null
  CR_WARNING="Achtung Anchor"
  run cr_pick_fzf "$(printf 'Draussen:\n'; seq 1 20)" $'s-1\teins'
  [ "$output" = "__QUIT__" ]
  grep -qx 'Achtung Anchor' "$BATS_TEST_TMPDIR/fzf-args"
  grep -q -e '^--preview=' "$BATS_TEST_TMPDIR/fzf-args"
  run grep 'Achtung' "$BATS_TEST_TMPDIR/fzf-pane"
  [ "$status" -eq 1 ]
  # And with nothing else to say there is no pane for it.
  run cr_pick_fzf "" $'s-1\teins'
  grep -qx 'Achtung Anchor' "$BATS_TEST_TMPDIR/fzf-args"
  run grep -e '--preview' "$BATS_TEST_TMPDIR/fzf-args"
  [ "$status" -eq 1 ]
}
