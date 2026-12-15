bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

# What only a real terminal shows: fzf's full screen covers whatever was printed before it,
# and claude's does the same to a note of the launch.

setup() {
  cr_setup
  export CR_NEW_DIR="$BATS_TEST_TMPDIR/projects-root"
  mkdir -p "$CR_NEW_DIR/vorhanden"
}
teardown() {
  [ -d "${CR_NEW_DIR:-}" ] && chmod 700 "$CR_NEW_DIR"
  # A picker that outlived its terminal, where a test is about that.
  [ ! -s "$BATS_TEST_TMPDIR/picker.pid" ] || kill -9 "$(cat "$BATS_TEST_TMPDIR/picker.pid")" 2>/dev/null
  cr_teardown
}

need_fzf() { command -v fzf >/dev/null || skip "fzf not installed"; }
# The test's own server, also where CR_TMUX is a stand-in.
main_tmux() { $CR_REAL_TMUX -f /dev/null -L "$CR_SOCKET" "$@"; }
sessions() { main_tmux list-sessions -F '#{session_name}' | LC_ALL=C sort; }

# menu_open: the menu in fzf, with one_session's ABC-123 highlighted.
menu_open() {
  on_terminal 'claude-remote --pick'
  cr_await 10 shows 'ABC-123'
}
# new_session_in <input>: choose "neue Session" and answer the directory prompt.
new_session_in() {
  keys Down Enter
  cr_await 5 shows 'Verzeichnis (leer ='
  keys "$1" Enter
}
# readable <message>: it is on the screen with the pause below it, and one key later the
# menu is back.
readable() {
  cr_await 5 shows 'Weiter mit Enter'
  shows "$1"
  run shows 'Session>'
  [ "$status" -ne 0 ]
  keys Enter
  cr_await 5 shows 'Session>'
}

# --- the menu's messages ---------------------------------------------------------------

@test "fzf menu: a mistyped path is said before the menu covers it" {
  need_fzf
  one_session
  menu_open
  new_session_in /gibt/es/nicht
  readable 'Kein Verzeichnis: /gibt/es/nicht'
}

@test "fzf menu: a project that cannot be created is said before the menu covers it" {
  need_fzf
  one_session
  chmod 500 "$CR_NEW_DIR" # as a full disk would refuse it
  menu_open
  new_session_in neu
  cr_await 5 shows 'Anlegen? [j/N]'
  keys j Enter
  readable 'nicht anlegen'
  [ "$(sessions)" = "Projects-1" ]
}

@test "fzf menu: a session that cannot be ended is said before the menu covers it" {
  need_fzf
  one_session
  export CR_TMUX="$(stub tmux-nokill "[ \"\$1\" != kill-session ] || exit 1
exec '$CR_REAL_TMUX' -f /dev/null -L '$CR_SOCKET' \"\$@\"")"
  menu_open
  keys C-x
  cr_await 5 shows 'Session ABC-123 (Projects-1) beenden? [j/N]'
  keys j Enter
  readable 'Konnte Projects-1 nicht beenden'
}

@test "fzf menu: a launch that fails is said before the menu covers it" {
  need_fzf
  one_session
  export CR_TMUX="$(stub tmux-nonew "[ \"\$1\" != new-session ] || { echo 'create session failed' >&2; exit 1; }
exec '$CR_REAL_TMUX' -f /dev/null -L '$CR_SOCKET' \"\$@\"")"
  menu_open
  new_session_in vorhanden
  readable 'create session failed'
}

@test "fzf menu: an attach tmux refuses is said before the menu covers it" {
  # tmux refuses a client that sits in a pane of the same server, so for once the menu runs
  # there. For an entry and for a new session alike.
  need_fzf
  one_session
  export CR_TMUX="$CR_REAL_TMUX -f /dev/null -L $CR_SOCKET"
  UI_SOCKET="$CR_SOCKET"
  menu_open
  keys ABC
  cr_await 2 shows '1/2' # fzf searches in the background: an Enter right away is too early
  keys Enter
  readable 'sessions should be nested with care'
  keys neue
  cr_await 2 shows '1/2'
  keys Enter
  cr_await 5 shows 'Verzeichnis (leer ='
  keys vorhanden Enter
  readable 'sessions should be nested with care'
}

@test "fzf menu: after a detach the menu is back without a key" {
  need_fzf
  one_session
  menu_open
  keys Enter
  cr_await 5 test -s "$ATTACH_LOG"
  cr_await 5 shows 'Session>'
  run shows 'Weiter mit Enter'
  [ "$status" -ne 0 ]
}

@test "fzf menu: an entry is attached for real, and the menu is back after the detach" {
  # The other tests record the attach or have it refused; this one needs tmux to take the
  # terminal the menu hands it, and to draw on it: through one opened only for reading keys
  # arrive, but the screen stays blank. TMUX unset, as outside of tmux.
  need_fzf
  [ -x /bin/bash ] || skip "no /bin/bash"
  one_session
  export CR_TMUX="$CR_REAL_TMUX -f /dev/null -L $CR_SOCKET"
  $CR_TMUX send-keys -t =Projects-1: 'BILD-DER-SESSION' # echoed by the pane's terminal
  on_terminal "unset TMUX; /bin/bash '$REPO_ROOT/bin/claude-remote' --pick"
  clients() { [ "$(main_tmux list-clients -t =Projects-1 2>/dev/null | wc -l)" -eq "$1" ]; }
  for _ in 1 2; do
    cr_await 10 shows 'ABC-123'
    keys Enter
    cr_await 5 clients 1
    cr_await 5 shows 'BILD-DER-SESSION'
    main_tmux detach-client -s =Projects-1
    cr_await 5 clients 0
    cr_await 5 shows 'Session>'
  done
  # And a question after it waits.
  keys C-x
  cr_await 5 shows 'Session ABC-123 (Projects-1) beenden? [j/N]'
  sleep 1
  run shows 'Session>'
  [ "$status" -ne 0 ]
}

@test "fzf menu: after an attach its questions still wait for an answer" {
  # What the iPad saw: tmux leaves the terminal non-blocking, and there bash 3.2 returns
  # from a read at once. An empty answer to this prompt starts a session in CR_NEW_DIR.
  need_fzf
  [ -x /bin/bash ] || skip "no /bin/bash"
  one_session
  export CR_TMUX="$(stub tmux-nonblock "if [ \"\$1\" = attach ]; then
  echo x >>'$ATTACH_LOG'
  exec /usr/bin/perl -MFcntl -e 'fcntl(STDIN, F_SETFL, fcntl(STDIN, F_GETFL, 0) | O_NONBLOCK)'
fi
exec '$CR_REAL_TMUX' -f /dev/null -L '$CR_SOCKET' \"\$@\"")"
  on_terminal "/bin/bash '$REPO_ROOT/bin/claude-remote' --pick"
  cr_await 10 shows '＋ neue Session'
  keys Enter
  cr_await 5 test -s "$ATTACH_LOG"
  cr_await 5 shows 'ABC-123'
  keys C-x
  cr_await 5 shows 'Session ABC-123 (Projects-1) beenden? [j/N]'
  sleep 1
  keys j Enter
  gone() { ! main_tmux has-session -t =Projects-1 2>/dev/null; }
  cr_await 5 gone
}

@test "fzf menu: Ctrl-D at the directory prompt starts nothing" {
  need_fzf
  one_session
  menu_open
  keys Down Enter
  cr_await 5 shows 'Verzeichnis (leer ='
  keys C-d
  cr_await 5 shows 'Session>'
  [ "$(sessions)" = "Projects-1" ]
}

# --- what the menu shows in fzf --------------------------------------------------------

@test "fzf menu: an ended session's line reaches no other whose name begins like it" {
  need_fzf
  cr_make_session demo-12345 >/dev/null
  sleep 1.1
  cr_make_session demo-1234 >/dev/null # on top, as the newer one
  main_tmux select-pane -t =demo-1234: -T '✳ Alt'
  main_tmux select-pane -t =demo-12345: -T '✳ Jung'
  export CR_TMUX="$CR_REAL_TMUX -f /dev/null -L $CR_SOCKET" CR_AGENTS=false
  on_terminal 'unset TMUX; claude-remote --pick'
  cr_await 5 shows 'reduzierte Anzeige'
  main_tmux kill-session -t =demo-1234
  keys C-x
  cr_await 5 shows 'beenden? [j/N]'
  keys j Enter
  cr_await 5 shows 'Konnte demo-1234 nicht beenden'
  main_tmux has-session -t =demo-12345
}

@test "an fzf that fails on the first draw gives way to the numbered menu with all details" {
  one_session
  stub fzf "cat >/dev/null; exit 2" >/dev/null
  on_terminal 'claude-remote --pick'
  cr_await 10 shows 'Auswahl:'
  shows 'fzf ist ausgefallen'
  shows '5% opus'
}

@test "fzf menu: the sessions outside claude-remote join the header, or a pane of their own" {
  need_fzf
  one_session
  local n i
  for n in 3 12; do
    claudes "$(main_tmux list-panes -t Projects-1 -F '#{pane_pid}')"
    for ((i = 0; i < n; i++)); do
      a_claude $((990000 + i)) "draussen$i"
      echo running >"$FAKE_PS_DIR/$((990000 + i)).lstart"
    done
    on_terminal 'claude-remote --pick'
    cr_await 8 shows 'draussen0'
    shows 'Ohne claude-remote (nicht attachbar):'
    shows 'ABC-123 #'
    if [ "$n" -eq 12 ]; then
      shows 'blättern'
      keys C-f C-f C-f
      cr_await 3 shows 'draussen11'
      shows 'Ohne claude-remote (nicht attachbar):'
    else
      run shows 'blättern'
      [ "$status" -ne 0 ]
    fi
    $UI_TMUX kill-session -t ui
  done
}

@test "fzf menu: no text of a session is run or read as a command of fzf" {
  need_fzf
  one_session
  # Short, since the columns are cut before fzf sees them: 38 characters, the last one 24.
  cd "$BATS_TEST_TMPDIR"
  evil="a')+abort \$(touch p) \`touch p\` {1}]"
  $CR_REAL_TMUX -f /dev/null -L "$CR_SOCKET" select-pane -t Projects-1 -T "✳ $evil"
  a_claude 999999 "$evil"
  echo running >"$FAKE_PS_DIR/999999.lstart"
  jq --arg t "$evil" '.[0].status = "waiting" | .[0].waitingFor = $t' "$AGENTS_FIXTURE" >"$BATS_TEST_TMPDIR/evil.json"
  export AGENTS_FIXTURE="$BATS_TEST_TMPDIR/evil.json"
  on_terminal "cd '$BATS_TEST_TMPDIR' && claude-remote --pick"
  cr_await 8 shows '5% opus'
  [ "$(screen | grep -cF "$evil")" -eq 2 ]
  shows "a')+abort \$(touch p) \`t"
  shows 'Ohne claude-remote'
  [ ! -e "$BATS_TEST_TMPDIR/p" ]
}

# --- fzf fails ---------------------------------------------------------------------------

@test "fzf that cannot start gives way to the numbered menu, for good" {
  # It looked like ESC: the picker ended, and with it the iPad's connection.
  one_session
  stub fzf "echo x >>'$BATS_TEST_TMPDIR/fzf-calls'; cat >/dev/null; echo 'unknown option: --neu' >&2; exit 2" >/dev/null
  on_terminal 'claude-remote --pick'
  cr_await 10 shows 'Auswahl:'
  shows 'unknown option: --neu'
  shows '(fzf ist ausgefallen, Status 2 — weiter mit dem einfachen Menü)'
  shows 'ABC-123'
  keys r Enter
  twice() { [ "$(screen | grep -c 'Auswahl:')" -eq 2 ] || [ "$(screen | grep -c 'Claude-Sessions:')" -eq 2 ]; }
  cr_await 10 twice
  [ "$(wc -l <"$BATS_TEST_TMPDIR/fzf-calls")" -eq 1 ]
  keys 1 Enter
  cr_await 5 test -s "$ATTACH_LOG"
}

@test "fzf that cannot start leaves its reason readable" {
  # Leaving an alternate screen nobody is on puts the cursor back to where it was when one
  # was last used, and the menu is painted over what fzf said.
  one_session
  stub fzf "cat >/dev/null; echo 'unknown option: --neu' >&2; exit 2" >/dev/null
  on_terminal 'printf "\033[?1049h\033[?1049l"; for i in 1 2 3 4 5; do echo "Zeile $i, die schon da war"; done; claude-remote --pick'
  cr_await 10 shows 'Auswahl:'
  for text in 'Zeile 1, die schon da war' 'Zeile 5, die schon da war' 'unknown option: --neu' 'Claude-Sessions:'; do
    screen | grep -qx "$text *"
  done
}

# menu_without_hangup <bash>: the menu with SIGHUP ignored, as it is while a restart runs,
# and its pid in picker.pid. Through exec, so that it leads the terminal's session as an SSH
# forced command does: the end of another leader would revoke the terminal, and a wait for
# it end by itself.
menu_without_hangup() {
  on_terminal "echo \$\$ >'$BATS_TEST_TMPDIR/picker.pid'; trap '' HUP; exec $1 '$REPO_ROOT/bin/claude-remote' --pick"
}
# ends_without_terminal <seconds>: the terminal goes away; the picker must, too.
ends_without_terminal() {
  local pid
  pid="$(cat "$BATS_TEST_TMPDIR/picker.pid")"
  kill -0 "$pid"
  $UI_TMUX kill-session -t ui
  ended() { ! kill -0 "$pid" 2>/dev/null; }
  cr_await "$1" ended || return 1 # spelled out: errexit is off where the caller has `||`
  rm "$BATS_TEST_TMPDIR/picker.pid"
}

@test "the menu ends when its terminal is gone, also where the hangup was ignored" {
  # fzf then fails, the numbered menu reads the end of the input, and bash 3.2 put the menu
  # it could not print in front of the answer: an endless loop. fzf itself takes a while to
  # give up on a dead terminal.
  need_fzf
  [ -x /bin/bash ] || skip "no /bin/bash"
  one_session
  menu_without_hangup /bin/bash
  cr_await 10 shows '＋ neue Session'
  new_session_in /gibt/es/nicht
  cr_await 5 shows 'Weiter mit Enter'
  ends_without_terminal 20
}

@test "the menu ends wherever it waits when its terminal goes away" {
  # A terminal whose other end is gone can still be named, but opening it by that name
  # waits for ever. The numbered menu, to not wait for fzf each time.
  [ -x /bin/bash ] || skip "no /bin/bash"
  one_session
  stub fzf 'cat >/dev/null; exit 2' >/dev/null
  export CR_TMUX="$CR_REAL_TMUX -f /dev/null -L $CR_SOCKET"
  clients() { [ "$(main_tmux list-clients -t =Projects-1 2>/dev/null | wc -l)" -eq 1 ]; }
  for sh in /bin/bash bash; do
    for at in menu directory kill attach; do
      menu_without_hangup "env -u TMUX $sh"
      cr_await 10 shows 'Auswahl:'
      case $at in
        menu) ;;
        directory) keys 2 Enter && cr_await 5 shows 'Verzeichnis (leer =' ;;
        kill) keys k1 Enter && cr_await 5 shows 'beenden? [j/N]' ;;
        attach) keys 1 Enter && cr_await 5 clients ;;
      esac
      ends_without_terminal 10 || { echo "$sh, waiting at: $at" >&2; return 1; }
    done
  done
  [ "$(sessions)" = "Projects-1" ]
}

@test "fzf that dies on the spot leaves a numbered menu that can be typed into" {
  # Killed, it cannot put the terminal back: no echo, and Enter is no line end.
  need_fzf
  one_session
  menu_open
  tty="$($UI_TMUX display-message -p -t ui '#{pane_tty}')"
  pid="$(/bin/ps -t "${tty#/dev/}" -o pid=,comm= | awk '$2 ~ /fzf$/ { print $1 }')"
  [ -n "$pid" ]
  kill -9 "$pid"
  cr_await 5 shows 'Auswahl:'
  keys 1 Enter
  cr_await 5 test -s "$ATTACH_LOG"
  [ "$(cat "$ATTACH_LOG")" = "attach -t =Projects-1" ]
  [ "$($UI_TMUX display-message -p -t ui '#{alternate_on}#{mouse_any_flag}')" = 00 ]
}

@test "fzf menu: ESC still ends it" {
  need_fzf
  one_session
  menu_open
  keys Escape
  cr_await 5 shows 'ENDE 0'
}

@test "fzf menu: Enter on a search without a match leaves it open" {
  # It ended the picker, and with it the iPad's connection, over a typing mistake.
  need_fzf
  one_session
  menu_open
  keys zzq
  cr_await 5 shows '0/2'
  keys Enter
  sleep 1
  shows 'Session> zzq' # still there, with what was typed
  run shows 'ENDE'
  [ "$status" -ne 0 ]
  [ ! -e "$ATTACH_LOG" ]
  keys C-u
  cr_await 5 shows 'ABC-123'
  keys Enter
  cr_await 5 test -s "$ATTACH_LOG"
  [ "$(cat "$ATTACH_LOG")" = "attach -t =Projects-1" ]
}

@test "fzf menu: every key is named on an 80-column terminal" {
  need_fzf
  one_session
  menu_open
  for key in 'Enter: attach' 'Ctrl-X: beenden' 'Ctrl-R: aktualisieren' 'Ctrl-T: Server neu starten' 'ESC: beenden'; do
    shows "$key"
  done
}

# --- a direct launch without the anchor ------------------------------------------------

@test "launch: without the anchor it waits for Enter before claude covers the note" {
  one_session
  agent_installed
  on_terminal 'claude-remote -l proj'
  cr_await 5 shows 'Enter startet trotzdem, Ctrl-C bricht ab'
  shows 'Anchor fehlt'
  sleep 1
  [ "$(sessions)" = "Projects-1" ]
  keys Enter
  cr_await 5 test -s "$ATTACH_LOG"
  [[ "$(sessions)" =~ ^Projects-1$'\n'proj-[0-9]+$ ]]
}

@test "launch: Ctrl-C and Ctrl-D at that question start nothing" {
  one_session
  agent_installed
  for key in C-c C-d; do
    on_terminal 'claude-remote -l proj'
    cr_await 5 shows 'Enter startet trotzdem'
    keys "$key"
    cr_await 5 shows 'ENDE'
    run shows 'ENDE 0'
    [ "$status" -ne 0 ]
    [ "$key" = C-c ] || shows 'Nicht gestartet.'
    [ "$(sessions)" = "Projects-1" ]
    [ ! -e "$ATTACH_LOG" ]
    $UI_TMUX kill-session -t ui
  done
}

@test "launch: with the anchor it neither warns nor waits" {
  one_session
  agent_installed
  $CR_TMUX new-session -d -s _cr_anchor
  on_terminal 'claude-remote -l proj'
  cr_await 5 test -s "$ATTACH_LOG"
  run shows 'Anchor'
  [ "$status" -ne 0 ]
}

@test "launch: where nobody can answer it warns and goes on" {
  one_session
  agent_installed
  cd "$BATS_TEST_TMPDIR"
  # --no-attach, whose stdout is the session's name and nothing else.
  run --separate-stderr claude-remote --no-attach -l proj </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^proj-[0-9]+$ ]]
  [[ "$stderr" == *"Anchor fehlt"* ]]
  [[ "$stderr" != *"Enter startet"* ]]
  # On a terminal as well: claude does not cover anything there.
  on_terminal 'claude-remote --no-attach -l zwei'
  cr_await 5 shows 'ENDE 0'
  shows 'Anchor fehlt'
  run shows 'Enter startet'
  [ "$status" -ne 0 ]
  # And an attach without a terminal.
  run claude-remote -l drei </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Anchor fehlt"* ]]
}

@test "launch: where the question cannot be read it goes on as well" {
  one_session
  agent_installed
  for to in /dev/null '&-'; do
    rm -f "$ATTACH_LOG"
    on_terminal "claude-remote -l proj 2>$to"
    cr_await 5 test -s "$ATTACH_LOG"
    $UI_TMUX kill-session -t ui
  done
}

@test "launch: a server the anchor started needs no question once only its session is gone" {
  # Keychain and LAN come with the server. The anchor does not come back while it runs, so
  # every launch would ask, and recommend a restart that ends every session for nothing.
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  cr_ensure_anchor
  one_session
  agent_installed
  $CR_REAL_TMUX -f /dev/null -L "$CR_SOCKET" kill-session -t =_cr_anchor
  run cr_anchor_warning launch
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run cr_anchor_warning
  [ -z "$output" ]
}

@test "launch: the note gives no advice that only the menu can follow" {
  # No server yet: the anchor comes by itself, but not once this launch has made a server.
  agent_installed loaded no-app
  cd "$BATS_TEST_TMPDIR"
  run --separate-stderr claude-remote --no-attach -l proj </dev/null
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"läuft noch nicht"*"erneut starten"*"keine neue Session starten"* ]]
  [[ "$stderr" != *"Ctrl-R"* ]]
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  # A server without the anchor by now, in every state of the agent.
  for state in "loaded app" "loaded no-app" "unloaded app" "logged-out app"; do
    # shellcheck disable=SC2086 # two words
    agent_installed $state
    run cr_anchor_warning launch
    [ "${#lines[@]}" -ge 2 ]
    [[ "$output" != *"Ctrl-R"* ]]
  done
  # tmux fails: the launch is about to say so itself.
  CR_TMUX=/nicht/da/tmux run cr_anchor_warning launch
  [ -z "$output" ]
}
