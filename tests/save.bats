#!/usr/bin/env bats
# --save and --restore [<file>]: keep the sessions across a Mac restart. The save is the
# restart's snapshot written to a fixed file (CR_SAVE_FILE, pinned by cr_setup into the
# test's tmp dir) with nothing stopped; --restore reads that file when it is given none,
# else the file it is given. Every run stays on cr_setup's pins (isolated tmux socket,
# ps stub, no real launchctl), so a wrong branch can stop or kickstart nothing; the one
# production-shape test runs a tmux without -L, fenced to its own TMUX_TMPDIR.
load helpers

BATS_TEST_TIMEOUT=${BATS_TEST_TIMEOUT:-120}

setup() {
  cr_setup
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  export CR_EXIT_DIR="$BATS_TEST_TMPDIR/exit"
  f="$BATS_TEST_TMPDIR/snap.tsv"
}
teardown() { cr_teardown; }

# One snapshot row: name pid start verdict reason session_id status last_cwd args title
row() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@"; }

# Make the pane process <pid> look like a restorable claude with session <sid>.
restorable() {
  printf 'claude --brief\n' >"$FAKE_PS_DIR/$1.args"
  printf 'Mon Nov 16 19:56:19 2026\n' >"$FAKE_PS_DIR/$1.lstart"
  printf '{"sessionId":"%s","kind":"interactive","status":"idle","procStart":"Mon Nov 16 19:56:19 2026","name":"Warenkorb","nameSource":"user","entrypoint":"cli"}' \
    "$2" >"$CR_SESSIONS_DIR/$1.json"
}

# A previous save, so a test can show that it survives.
old_save() {
  mkdir -p "${CR_SAVE_FILE%/*}"
  row old-1 1 /tmp ok "" OLD idle "" "" >"$CR_SAVE_FILE"
}

# No temp file of a save is left behind in the save dir.
no_temp_file() {
  [ -z "$(find "${CR_SAVE_FILE%/*}" -name '.sessions.*')" ]
}

# abtop_fixture <pid>…: an abtop report listing each pid as a claude session. A pid no
# pane carries stands for a claude running outside claude-remote — given a
# $FAKE_PS_DIR/<pid>.lstart, without which it counts as ended and is not listed.
abtop_fixture() {
  local fx="${BATS_TEST_TMPDIR}/abtop.json" sep="" pid
  {
    printf '{ "sessions": ['
    for pid in "$@"; do
      printf '%s{ "agent_cli":"claude","pid":%s,"project_name":"Projects","status":"Waiting","model":"opus","context_percent":5,"current_task":"waiting" }' "$sep" "$pid"
      sep=","
    done
    printf '] }\n'
  } >"$fx"
  export ABTOP_FIXTURE="$fx"
}

# --- saving -------------------------------------------------------------------

@test "save writes the sessions to the save file and stops nothing" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  server=$(cr_server_pid)
  run cr_save_sessions
  [ "$status" -eq 0 ]
  grep -qx "Gespeichert: $CR_SAVE_FILE" <<<"$output"
  grep -qx 'Wiederherstellbar: 1 von 1 Sessions' <<<"$output"
  grep -qx 'Wiederherstellen: claude-remote --restore' <<<"$output"
  [ "$(cut -f1,4,6 "$CR_SAVE_FILE")" = $'proj-1\tok\tS1' ]
  [ "$(cr_server_pid)" = "$server" ]
  $CR_TMUX has-session -t "=proj-1"
  $CR_TMUX has-session -t "=$CR_ANCHOR"
  # A first save has no previous one to keep.
  [ ! -e "$CR_SAVE_FILE.prev" ]
  [[ "$output" != *"Vorheriger Stand"* ]]
  no_temp_file
}

@test "the save file and the directories it creates are private" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  run cr_save_sessions
  [ "$status" -eq 0 ]
  [ "$(/bin/ls -l "$CR_SAVE_FILE" | cut -c1-10)" = "-rw-------" ]
  # Both missing levels (state/claude-remote) are created, both private.
  [ "$(/bin/ls -ld "${CR_SAVE_FILE%/*}" | cut -c1-10)" = "drwx------" ]
  [ "$(/bin/ls -ld "$BATS_TEST_TMPDIR/state" | cut -c1-10)" = "drwx------" ]
}

@test "the default save file survives a reboot: under XDG_STATE_HOME or ~/.local/state" {
  # cr_setup pins CR_SAVE_FILE, so the default is checked on its own here. A default in
  # a temporary directory would pass every other test and lose the save at boot.
  local lib="$REPO_ROOT/lib/claude-remote-lib.sh"
  run env -u CR_SAVE_FILE -u XDG_STATE_HOME HOME=/h bash -c ". '$lib'; printf '%s' \"\$CR_SAVE_FILE\""
  [ "$output" = /h/.local/state/claude-remote/sessions.tsv ]
  run env -u CR_SAVE_FILE XDG_STATE_HOME=/xdg HOME=/h bash -c ". '$lib'; printf '%s' \"\$CR_SAVE_FILE\""
  [ "$output" = /xdg/claude-remote/sessions.tsv ]
}

@test "a save with restorable and unrestorable sessions keeps both and counts them" {
  # The skip rows stay in the file: the restore names them after the reboot too.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  cr_make_session other-2 >/dev/null # no ps answer: not a claude process
  run cr_save_sessions
  [ "$status" -eq 0 ]
  grep -qx 'Wiederherstellbar: 1 von 2 Sessions' <<<"$output"
  grep -qx '  - other-2: kein Claude-Prozess' <<<"$output"
  [ "$(cut -f1,4 "$CR_SAVE_FILE" | LC_ALL=C sort)" = $'other-2\tskip\nproj-1\tok' ]
}

@test "a failed save exits 1 under both names" {
  # So that `claude-remote --save && sudo shutdown -r now` does not restart unsaved.
  run env -u TMUX claude-remote --save
  [ "$status" -eq 1 ]
  run env -u TMUX claude-remote-pick --save
  [ "$status" -eq 1 ]
}

@test "a save whose rename fails removes its temp file and keeps the previous save" {
  # An immutable previous save cannot be replaced: the write aside has happened, the
  # rename (or the .prev link) fails, and the temp file must not stay behind.
  old_save
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  chflags uchg "$CR_SAVE_FILE"
  run cr_save_sessions
  chflags nouchg "$CR_SAVE_FILE"
  [ "$status" -eq 1 ]
  grep -qF "konnte nicht geschrieben werden – der bisherige Stand bleibt unverändert." <<<"$output"
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "old-1" ]
  no_temp_file
}

@test "a new save replaces the previous one and keeps it as .prev" {
  # A save with fewer sessions (one started after the reboot, before the restore) must
  # not lose the fuller one for good: --restore <file>.prev brings it back.
  old_save
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  run cr_save_sessions
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "proj-1" ]
  [ "$(cut -f1 "$CR_SAVE_FILE.prev")" = "old-1" ]
  grep -qx "Vorheriger Stand: $CR_SAVE_FILE.prev" <<<"$output"
  no_temp_file
  # A third save moves the second one into .prev in turn, still private: .prev is the
  # save this code wrote (old_save's fixture was not, so its mode proves nothing).
  run cr_save_sessions
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CR_SAVE_FILE.prev")" = "proj-1" ]
  [ "$(/bin/ls -l "$CR_SAVE_FILE.prev" | cut -c1-10)" = "-rw-------" ]
}

@test "a save of a server without sessions keeps the previous save" {
  # E.g. right after the reboot, before the restore: overwriting would lose the sessions.
  old_save
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  run cr_save_sessions
  [ "$status" -eq 1 ]
  grep -qF 'Keine wiederherstellbare Session – der bisherige Stand bleibt unverändert.' <<<"$output"
  # Nothing to summarise: a "0 von 0" would only be noise.
  [[ "$output" != *"Wiederherstellbar"* ]]
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "old-1" ]
  [ ! -e "$CR_SAVE_FILE.prev" ]
  no_temp_file
}

@test "a refused first save says that nothing was saved" {
  # No previous save exists, so there is no "bisheriger Stand" to keep.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  run cr_save_sessions
  [ "$status" -eq 1 ]
  grep -qF 'Keine wiederherstellbare Session – es wurde nichts gespeichert.' <<<"$output"
  [ ! -e "$CR_SAVE_FILE" ]
}

@test "a save file path that is a directory is refused, not saved into" {
  # mv would move the new file INTO the directory and report success.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  mkdir -p "$CR_SAVE_FILE"
  run cr_save_sessions
  [ "$status" -eq 1 ]
  grep -qF "$CR_SAVE_FILE konnte nicht geschrieben werden" <<<"$output"
  [ -z "$(find "$CR_SAVE_FILE" -mindepth 1)" ]
  no_temp_file
}

@test "a save names the Claude sessions running outside claude-remote" {
  # A claude in a plain terminal tab is not in the save; "1 von 1" alone would read
  # complete. abtop reports it, no pane carries its pid.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  abtop_fixture "$pid" 999991 999992
  echo running | tee "$FAKE_PS_DIR/999991.lstart" >"$FAKE_PS_DIR/999992.lstart"
  printf '{"entrypoint":"sdk-py"}' >"$CR_SESSIONS_DIR/999991.json"
  run cr_save_sessions
  [ "$status" -eq 0 ]
  grep -qx 'Ohne claude-remote (nicht gespeichert, nicht wiederherstellbar):' <<<"$output"
  grep -qE '^  . Projects #999991 .* SDK$' <<<"$output"
  grep -qE '^  . Projects #999992 .* —$' <<<"$output"
}

@test "a save says when abtop was too slow to name the sessions outside claude-remote" {
  # Without a word "1 von 1" reads as complete, right before a restart of the Mac.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  restorable "$(cr_make_session proj-1)" S1
  export CR_ABTOP="$(stub abtop-slow 'exec sleep 60')" CR_ABTOP_TIMEOUT=1
  run env -u TMUX claude-remote --save
  [ "$status" -eq 0 ]
  [[ "$output" == *"abtop braucht länger als 1 s"*"ohne claude-remote nicht geprüft"* ]]
  [ -s "$CR_SAVE_FILE" ]
}

@test "a refused save lists the sessions outside claude-remote too" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  abtop_fixture 999991
  echo running >"$FAKE_PS_DIR/999991.lstart"
  run cr_save_sessions
  [ "$status" -eq 1 ]
  grep -qx 'Ohne claude-remote (nicht gespeichert, nicht wiederherstellbar):' <<<"$output"
  grep -qF 'Projects #999991' <<<"$output"
}

@test "the save note without abtop does not end a caller under set -e" {
  unset ABTOP_FIXTURE # the abtop stub now exits 1
  run bash -c 'set -euo pipefail; source "$1"; _cr_save_outside_note; echo weiter' _ "$REPO_ROOT/lib/claude-remote-lib.sh"
  [ "$status" -eq 0 ]
  [ "$output" = weiter ]
}

@test "a save with every Claude session under claude-remote adds no such note" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  abtop_fixture "$pid"
  run cr_save_sessions
  [ "$status" -eq 0 ]
  [[ "$output" != *"Ohne claude-remote"* ]]
}

@test "a save with only unrestorable sessions names why and keeps the previous save" {
  old_save
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  cr_make_session proj-1 >/dev/null # no ps answer: not a claude process
  run cr_save_sessions
  [ "$status" -eq 1 ]
  grep -qx '  - proj-1: kein Claude-Prozess' <<<"$output"
  grep -qF 'Keine wiederherstellbare Session – der bisherige Stand bleibt unverändert.' <<<"$output"
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "old-1" ]
}

@test "a save without a server says so, keeps the previous save and births none" {
  old_save
  run cr_save_sessions
  [ "$status" -eq 1 ]
  grep -qF 'Kein tmux-Server läuft.' <<<"$output"
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "old-1" ]
  run $CR_TMUX list-sessions
  [ "$status" -ne 0 ]
}

@test "a save that cannot be written keeps the previous save and leaves no temp file" {
  old_save
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  chmod 500 "${CR_SAVE_FILE%/*}"
  run cr_save_sessions
  chmod 700 "${CR_SAVE_FILE%/*}"
  [ "$status" -eq 1 ]
  grep -qF "konnte nicht geschrieben werden – der bisherige Stand bleibt unverändert." <<<"$output"
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "old-1" ]
  [ ! -e "$CR_SAVE_FILE.prev" ]
  no_temp_file
}

@test "save puts TMUX back for its caller" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  export TMUX="/some/foreign/sock,1,0"
  cr_save_sessions >/dev/null
  [ "$TMUX" = "/some/foreign/sock,1,0" ]
}

@test "save inside a foreign tmux saves the claude-remote server" {
  # Production shape: without -L, $TMUX would point the snapshot at the foreign server.
  cr_prod_setup
  local prod="tmux -f /dev/null" foreign="tmux -f /dev/null -L foreign_$$" fsock psock pid
  $prod new-session -d -s _cr_anchor
  cr_prod_fence $prod
  $prod new-session -d -s proj-1 'sleep 600'
  # `=proj-1:` names the session's pane; a bare `=proj-1` reads an empty pane_pid.
  pid="$($prod display-message -p -t '=proj-1:' '#{pane_pid}')"
  [ -n "$pid" ]
  restorable "$pid" S1
  $foreign new-session -d -s keep
  cr_prod_fence $foreign
  fsock="$($foreign display-message -p '#{socket_path}')"
  run env TMUX="$fsock,1,0" CR_TMUX="$prod" claude-remote --save
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "proj-1" ]
  # From inside a session of the claude-remote server itself: allowed, nothing stops.
  rm "$CR_SAVE_FILE"
  psock="$($prod display-message -p '#{socket_path}')"
  run env TMUX="$psock,1,0" CR_TMUX="$prod" claude-remote --save
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "proj-1" ]
  $prod has-session -t '=proj-1'
}

@test "claude-remote --save and claude-remote-pick --save both save" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  run env -u TMUX claude-remote --save
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "proj-1" ]
  rm "$CR_SAVE_FILE"
  run env -u TMUX claude-remote-pick --save
  [ "$status" -eq 0 ]
  [ "$(cut -f1 "$CR_SAVE_FILE")" = "proj-1" ]
}

@test "--save with further arguments refuses and saves nothing" {
  # Otherwise `claude-remote -l x --save` would hand --save to claude itself.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  for args in "--save -l x" "-l x --save" "--no-attach --save"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run env -u TMUX claude-remote $args
    [ "$status" -eq 2 ]
    grep -qF -- '--save steht allein' <<<"$output"
  done
  run env -u TMUX claude-remote-pick --save extra
  [ "$status" -eq 2 ]
  grep -qF -- '--save steht allein' <<<"$output"
  [ ! -e "$CR_SAVE_FILE" ]
  [ "$($CR_TMUX list-sessions -F '#{session_name}' | wc -l | tr -d ' ')" -eq 2 ]
}

@test "claude-remote: --save, --restore and --list after -- belong to claude" {
  export FAKE_CLAUDE_ARGV_FILE="$BATS_TEST_TMPDIR/argv"
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  cd "$BATS_TEST_TMPDIR"
  run env -u TMUX claude-remote --no-attach -l proj -- --save --restore --list
  [ "$status" -eq 0 ]
  cr_await 5 test -s "$FAKE_CLAUDE_ARGV_FILE"
  [ "$(cat "$FAKE_CLAUDE_ARGV_FILE")" = "--save --restore --list" ]
  [ ! -e "$CR_SAVE_FILE" ]
}

# --- restoring the save ---------------------------------------------------------

@test "claude-remote --restore without a file restores the save and names its time" {
  export FAKE_CLAUDE_ARGV_FILE="$BATS_TEST_TMPDIR/argv"
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  mkdir -p "${CR_SAVE_FILE%/*}"
  row proj-11 11 /tmp ok "" S1 idle "" "--brief" "" >"$CR_SAVE_FILE"
  touch -t 202611292040 "$CR_SAVE_FILE"
  run env -u TMUX claude-remote --restore
  [ "$status" -eq 0 ]
  grep -qx 'Gespeicherter Stand vom 29.11.2026 20:40' <<<"$output"
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
  [ "$(cat "$FAKE_CLAUDE_ARGV_FILE")" = "--brief --resume S1" ]
  $CR_TMUX list-sessions -F '#{session_name}' | grep -q '^proj-[0-9]*$'
  # The save stays, so a second --restore can retry what failed.
  [ -s "$CR_SAVE_FILE" ]
}

@test "claude-remote-pick --restore without a file restores the save" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  mkdir -p "${CR_SAVE_FILE%/*}"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$CR_SAVE_FILE"
  run env -u TMUX claude-remote-pick --restore
  [ "$status" -eq 0 ]
  [[ "$output" == *"Gespeicherter Stand vom "* ]]
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
}

@test "claude-remote --restore <file> restores that file without naming a save time" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  run env -u TMUX claude-remote --restore "$f"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
  [[ "$output" != *"Gespeicherter Stand"* ]]
}

@test "--restore without a save says how to make one and births no server" {
  run env -u TMUX claude-remote --restore
  [ "$status" -eq 1 ]
  grep -qF "Kein gespeicherter Stand unter $CR_SAVE_FILE – zuerst claude-remote --save." <<<"$output"
  run $CR_TMUX list-sessions
  [ "$status" -ne 0 ]
}

@test "--restore with a missing file says so and births no server" {
  run env -u TMUX claude-remote-pick --restore "$BATS_TEST_TMPDIR/nope.tsv"
  [ "$status" -eq 1 ]
  grep -qF "Snapshot-Datei $BATS_TEST_TMPDIR/nope.tsv fehlt oder ist nicht lesbar." <<<"$output"
  run $CR_TMUX list-sessions
  [ "$status" -ne 0 ]
}

@test "--restore with an empty file name restores nothing, rather than the save" {
  # `--restore "$snap"` with $snap unset: taken for "no file", it would bring back a save
  # that may be weeks old.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  mkdir -p "$(dirname "$CR_SAVE_FILE")"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$CR_SAVE_FILE"
  for bin in claude-remote claude-remote-pick; do
    run env -u TMUX "$bin" --restore ""
    [ "$status" -eq 1 ]
    grep -qF 'Der Name der Snapshot-Datei ist leer' <<<"$output"
  done
  [ "$($CR_TMUX list-sessions -F '#{session_name}' | grep -c '^proj-')" -eq 0 ]
}

@test "--restore with an unreadable file says so and starts nothing" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  chmod 000 "$f"
  run env -u TMUX claude-remote --restore "$f"
  chmod 600 "$f"
  [ "$status" -eq 1 ]
  grep -qF "Snapshot-Datei $f fehlt oder ist nicht lesbar." <<<"$output"
  [ "$($CR_TMUX list-sessions -F '#{session_name}' | grep -c '^proj-')" -eq 0 ]
}

@test "claude-remote --restore with more than a file, or after another option, refuses" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  # `--no-attach --restore` has a count --restore allows: only the must-come-first rule
  # refuses it.
  for args in "--restore $f extra" "-l x --restore" "--no-attach --restore $f" "--no-attach --restore"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run env -u TMUX claude-remote $args
    [ "$status" -eq 2 ]
    grep -qF -- '--restore steht allein (höchstens mit einer Snapshot-Datei).' <<<"$output"
  done
  run env -u TMUX claude-remote-pick --restore "$f" extra
  [ "$status" -eq 2 ]
  grep -qF -- '--restore steht allein (höchstens mit einer Snapshot-Datei).' <<<"$output"
  [ "$($CR_TMUX list-sessions -F '#{session_name}' | wc -l | tr -d ' ')" -eq 1 ]
}

@test "--restore waits for an anchor that comes up after the call" {
  # Right after login the LaunchAgent may not have started the anchor yet.
  export CR_ANCHOR_WAIT=10
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  (
    sleep 2
    $CR_TMUX new-session -d -s "$CR_ANCHOR"
  ) 3>&- &
  local birth=$!
  run env -u TMUX claude-remote-pick --restore "$f"
  # Before any assertion: a restore that fails fast must not leave the job to birth a
  # server after teardown, where nothing would end it.
  wait "$birth"
  [ "$status" -eq 0 ]
  # Said once, not once per poll.
  [ "$(grep -cF 'Warte auf den Anchor-Server (bis zu 10 s) …' <<<"$output")" -eq 1 ]
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
}

@test "an anchor born between the wait's two checks is taken, not blamed on the server" {
  # A tmux stand-in births the anchor right after the first has-session fails: the
  # server then exists, with the anchor. Treating that as "a server without the anchor"
  # would send the user to --restart for nothing.
  local real="$CR_TMUX" marker="$BATS_TEST_TMPDIR/born"
  export CR_TMUX="$(stub tmux-race "$real \"\$@\"
rc=\$?
if [ \"\$1\" = has-session ] && [ ! -e '$marker' ]; then : >'$marker'; $real new-session -d -s _cr_anchor; fi
exit \$rc")"
  run _cr_await_anchor
  export CR_TMUX="$real"
  [ -e "$marker" ]
  [ "$status" -eq 0 ]
}

@test "--restore restores into a server the anchor started, also once only its session is gone" {
  # That server is as good as with it (cr_anchor_warning says nothing either), and the
  # restart it recommended would end every session for nothing.
  cr_ensure_anchor
  cr_make_session bleibt >/dev/null
  $CR_TMUX kill-session -t "=$CR_ANCHOR"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  run env -u TMUX claude-remote --restore "$f"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
  [[ "$output" != *"nicht vom Anchor gestartet"* ]]
}

@test "the wait for the anchor outlasts a tmux that fails for a moment" {
  # "lost server" and the like say nothing about the anchor, so the wait goes on.
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  local real="$CR_TMUX" marker="$BATS_TEST_TMPDIR/failed"
  export CR_TMUX="$(stub tmux-hiccup "if [ ! -e '$marker' ]; then
  [ \"\$1\" = display-message ] && : >'$marker'
  echo 'lost server' >&2
  exit 1
fi
exec $real \"\$@\"")"
  run _cr_await_anchor
  export CR_TMUX="$real"
  [ -e "$marker" ]
  [ "$status" -eq 0 ]
}

@test "--restore without a server after the wait names the LaunchAgent" {
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  run env -u TMUX claude-remote --restore "$f"
  [ "$status" -eq 1 ]
  grep -qF 'Kein Anchor-Server läuft.' <<<"$output"
  grep -qF "Nach 2 s noch keiner – anstoßen mit: launchctl kickstart -k gui/$(id -u)/$CR_ANCHOR_LABEL, dann erneut --restore." <<<"$output"
  [[ "$output" != *"--restart"* ]]
  run $CR_TMUX list-sessions
  [ "$status" -ne 0 ]
}

@test "--restore while the saved sessions still run counts them as already active" {
  # E.g. the Mac restart was cancelled: each saved session is held by its own pane
  # process, which is a pane of this very server, not a leftover outside of it.
  export FAKE_PS_LIVE=1
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  run env -u TMUX claude-remote --save
  [ "$status" -eq 0 ]
  run env -u TMUX claude-remote --restore
  [ "$status" -eq 0 ]
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
  grep -qx '  - proj-1' <<<"$output"
  [[ "$output" == *"Bereits aktiv (nicht doppelt gestartet):"* ]]
  [[ "$output" != *"alter Prozess"* ]]
  [ "$($CR_TMUX list-sessions -F '#{session_name}' | grep -c '^proj-')" -eq 1 ]
}

@test "a partial restore names the command that retries it" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  mkdir -p "${CR_SAVE_FILE%/*}"
  {
    row proj-11 11 /tmp ok "" S1 idle "" "" ""
    row gone-12 12 "$BATS_TEST_TMPDIR/gone" ok "" S2 idle "" "" ""
  } >"$CR_SAVE_FILE"
  run env -u TMUX claude-remote --restore
  [ "$status" -eq 1 ]
  [[ "$output" == *"Wiederhergestellt: 1 von 2"* ]]
  grep -qx 'Erneut versuchen: claude-remote --restore' <<<"$output"
  cp "$CR_SAVE_FILE" "$f"
  run env -u TMUX claude-remote --restore "$f"
  [ "$status" -eq 1 ]
  grep -qx "Erneut versuchen: claude-remote --restore $f" <<<"$output"
}

@test "a complete restore names no retry" {
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  run env -u TMUX claude-remote --restore "$f"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Erneut versuchen"* ]]
}

@test "--restore with a server but no anchor fails at once and names the way out" {
  # The anchor app only births the anchor when no server runs, so waiting cannot help.
  export CR_ANCHOR_WAIT=10
  $CR_TMUX new-session -d -s other
  row proj-11 11 /tmp ok "" S1 idle "" "" "" >"$f"
  SECONDS=0
  run env -u TMUX claude-remote-pick --restore "$f"
  [ "$SECONDS" -lt 5 ]
  [ "$status" -eq 1 ]
  grep -qF 'Kein Anchor-Server läuft.' <<<"$output"
  grep -qF 'claude-remote --restart' <<<"$output"
  [ "$($CR_TMUX list-sessions -F '#{session_name}' | grep -c '^proj-')" -eq 0 ]
}

@test "a saved session comes back once its old process is gone" {
  # The reboot in miniature: save, the session's process ends, the anchor stays.
  export FAKE_PS_LIVE=1
  export FAKE_CLAUDE_ARGV_FILE="$BATS_TEST_TMPDIR/argv"
  $CR_TMUX new-session -d -s "$CR_ANCHOR"
  pid=$(cr_make_session proj-1)
  restorable "$pid" S1
  run env -u TMUX claude-remote --save
  [ "$status" -eq 0 ]
  $CR_TMUX kill-session -t "=proj-1"
  cr_await 5 bash -c "! kill -0 $pid 2>/dev/null"
  run env -u TMUX claude-remote --restore
  [ "$status" -eq 0 ]
  [[ "$output" == *"Wiederhergestellt: 1 von 1"* ]]
  [ "$(cat "$FAKE_CLAUDE_ARGV_FILE")" = "--brief --resume S1" ]
  $CR_TMUX list-sessions -F '#{session_name}' | grep -q '^proj-[0-9]*$'
}
