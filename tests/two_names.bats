bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

# One program, two names: claude-remote-pick is a symlink to claude-remote. Both take the
# same actions, except the anchor's two, which only claude-remote-pick has. They also
# differ in what happens without one (launch or menu) and in what becomes of an argument
# that is no action (handed to claude or refused).

setup() { cr_setup; }
teardown() {
  [ -n "${SUP_PID:-}" ] && kill "$SUP_PID" 2>/dev/null
  cr_teardown
}

# attach_spy: a tmux that records an attach instead of performing it (`run` has no terminal
# to attach) and exits it with $ATTACH_RC (default 0).
attach_spy() {
  ATTACH_LOG="$BATS_TEST_TMPDIR/attached"
  CR_TMUX="$(stub tmux-spy "if [ \"\$1\" = attach ]; then printf '%s\n' \"\$*\" >>'$ATTACH_LOG'; exit \"\${ATTACH_RC:-0}\"; fi
exec '$CR_REAL_TMUX' -f /dev/null -L '$CR_SOCKET' \"\$@\"")"
  export CR_TMUX
}

# one_session: one attachable session, tmux name Projects-1, shown as ABC-123, and an
# attach_spy.
one_session() {
  local pid
  pid="$(cr_make_session Projects-1)"
  $CR_TMUX select-pane -t Projects-1 -T '✳ ABC-123'
  printf '{ "sessions": [{ "agent_cli":"claude","pid":%s,"project_name":"Projects","status":"Waiting","model":"opus","context_percent":5,"current_task":"waiting" }] }\n' \
    "$pid" >"$BATS_TEST_TMPDIR/abtop.json"
  export ABTOP_FIXTURE="$BATS_TEST_TMPDIR/abtop.json"
  attach_spy
}

sessions() { $CR_TMUX list-sessions -F '#{session_name}'; }

@test "claude-remote-pick is a relative symlink to claude-remote" {
  # Relative, so it holds in every clone and worktree.
  [ "$(readlink "$REPO_ROOT/bin/claude-remote-pick")" = "claude-remote" ]
}

@test "claude-remote without any argument launches claude and attaches to it" {
  attach_spy
  mkdir "$BATS_TEST_TMPDIR/proj"
  cd "$BATS_TEST_TMPDIR/proj"
  run claude-remote </dev/null
  [ "$status" -eq 0 ]
  [[ "$(cat "$ATTACH_LOG")" =~ ^attach\ -t\ proj-[0-9]+$ ]]
  [[ "$output" != *"Claude-Sessions:"* ]]
}

@test "claude-remote --pick opens the menu claude-remote-pick opens, and launches nothing" {
  one_session
  # A closed port makes the launch's sshd heads-up due, so a run that got there shows it.
  export CR_SSH_PORT=1
  run --separate-stderr claude-remote-pick <<<q
  [ "$status" -eq 0 ]
  [[ "$output$stderr" == *"ABC-123"* ]]
  menu="$output" menu_err="$stderr"
  run --separate-stderr claude-remote --pick <<<q
  [ "$status" -eq 0 ]
  [ "$output" = "$menu" ]
  [ "$stderr" = "$menu_err" ]
  [ "$(sessions)" = "Projects-1" ]
}

@test "claude-remote --attach and -a attach the session shown under that name" {
  one_session
  for flag in --attach -a; do
    rm -f "$ATTACH_LOG"
    run claude-remote "$flag" ABC-123 </dev/null
    [ "$status" -eq 0 ]
    [ "$(cat "$ATTACH_LOG")" = "attach -t Projects-1" ]
  done
  [ "$(sessions)" = "Projects-1" ]
}

@test "claude-remote --attach with a partial name opens the menu on the candidates" {
  one_session
  run claude-remote --attach abc <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABC-123"* ]]
  [ ! -e "$ATTACH_LOG" ]
}

@test "claude-remote refuses --pick and --attach that do not stand alone" {
  # Otherwise `claude-remote -l x --pick` would hand --pick to claude itself.
  cr_abtop_spy
  for args in "--pick x" "-l x --pick" "--no-attach --pick" "--attach meine session" \
    "-a meine session" "-l x --attach y" "--no-attach -a"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run --separate-stderr claude-remote $args </dev/null
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [ "${#stderr_lines[@]}" -eq 1 ]
    # Under the name it was called by.
    grep -qE -- '^claude-remote: (--pick|--attach|-a) steht allein \(' <<<"$stderr"
    [ ! -e "$ABTOP_SPY_MARK" ]
  done
  # The last one was an --attach: what a surplus word most likely was.
  grep -qF 'einen Namen mit Leerzeichen in Anführungszeichen setzen' <<<"$stderr"
  run $CR_TMUX has-session
  [ "$status" -eq 1 ]
}

@test "claude-remote: --pick and --attach after -- belong to claude" {
  export FAKE_CLAUDE_ARGV_FILE="$BATS_TEST_TMPDIR/argv"
  cd "$BATS_TEST_TMPDIR"
  run claude-remote --no-attach -l proj -- --pick --attach x -a
  [ "$status" -eq 0 ]
  cr_await 5 test -s "$FAKE_CLAUDE_ARGV_FILE"
  [ "$(cat "$FAKE_CLAUDE_ARGV_FILE")" = "--pick --attach x -a" ]
}

@test "claude-remote hands an argument it does not know to claude, the anchor flags included" {
  # The restart finds its supervisors by `claude-remote-pick --supervise-anchor`
  # (_cr_supervisor_pids), so one started under the other name would be missed.
  export FAKE_CLAUDE_ARGV_FILE="$BATS_TEST_TMPDIR/argv"
  cd "$BATS_TEST_TMPDIR"
  for args in "--model opus" "--ensure-anchor" "--supervise-anchor"; do
    rm -f "$FAKE_CLAUDE_ARGV_FILE"
    # shellcheck disable=SC2086 # the words are the arguments
    run claude-remote --no-attach -l proj $args
    [ "$status" -eq 0 ]
    cr_await 5 test -s "$FAKE_CLAUDE_ARGV_FILE"
    [ "$(cat "$FAKE_CLAUDE_ARGV_FILE")" = "$args" ]
  done
}

@test "claude-remote-pick --pick is the menu too, and takes nothing after it" {
  one_session
  run claude-remote-pick --pick <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABC-123"* ]]
  run claude-remote-pick --pick x <<<q
  [ "$status" -eq 2 ]
  [[ "$output" == "claude-remote-pick: --pick steht allein"* ]]
}

@test "the installed claude-remote-pick link is the picker, and so is a link to that" {
  # As install.sh links it, and as a user's own shorthand may link on from there. The
  # refusal tells the names apart: the launch would hand --hlep to claude.
  mkdir "$BATS_TEST_TMPDIR/links"
  ln -s "$REPO_ROOT/bin/claude-remote-pick" "$BATS_TEST_TMPDIR/links/claude-remote-pick"
  ln -s claude-remote-pick "$BATS_TEST_TMPDIR/links/crp"
  ln -s "$REPO_ROOT/bin/claude-remote" "$BATS_TEST_TMPDIR/links/claude-remote"
  for name in claude-remote-pick crp; do
    run --separate-stderr "$BATS_TEST_TMPDIR/links/$name" --hlep </dev/null
    [ "$status" -eq 2 ]
    grep -qF 'claude-remote-pick: unbekanntes Argument „--hlep“' <<<"$stderr"
  done
  # And the installed claude-remote still launches, and ends there instead of going on into
  # the menu, which prints on stderr. So may the sshd heads-up, where Remote Login is off.
  cd "$BATS_TEST_TMPDIR"
  run --separate-stderr "$BATS_TEST_TMPDIR/links/claude-remote" --no-attach -l proj </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^proj-[0-9]+$ ]]
  [[ "$stderr" != *"Claude-Sessions:"* ]]
}

@test "a copy of the program named claude-remote-pick is the picker, not the launch" {
  # As `cp -RL` or an in-place edit leaves it: a regular file, so no link tells the name.
  mkdir -p "$BATS_TEST_TMPDIR/copy/bin"
  ln -s "$REPO_ROOT/lib" "$BATS_TEST_TMPDIR/copy/lib"
  cp "$REPO_ROOT/bin/claude-remote" "$BATS_TEST_TMPDIR/copy/bin/claude-remote-pick"
  ln -s bin/claude-remote-pick "$BATS_TEST_TMPDIR/copy/crp"
  for name in bin/claude-remote-pick crp; do
    run --separate-stderr "$BATS_TEST_TMPDIR/copy/$name" --hlep </dev/null
    [ "$status" -eq 2 ]
    grep -qF 'claude-remote-pick: unbekanntes Argument „--hlep“' <<<"$stderr"
  done
}

@test "every action is_action names has a branch that runs it, and the reverse" {
  # One only in the table would replace the launch and then do nothing.
  bin="$REPO_ROOT/bin/claude-remote"
  labels() { grep -oE '^ *-[-[:alnum:]]+( \| -[-[:alnum:]]+)*\)' | grep -oE -- '-[-[:alnum:]]+' | sort; }
  table="$(sed -n '/^is_action() {/,/^}/p' "$bin" | labels)"
  branches="$(sed -n '/^case $action in/,/^esac/p' "$bin" | labels)"
  grep -qx -- --attach <<<"$table"
  [ "$table" = "$branches" ]
}

@test "both names print the same help" {
  run --separate-stderr claude-remote --help
  [ "$status" -eq 0 ]
  help="$output"
  run --separate-stderr claude-remote-pick --help
  [ "$status" -eq 0 ]
  [ "$output" = "$help" ]
}

@test "claude-remote: an action's flag as a session name is a name, not an action" {
  one_session
  run claude-remote --attach --list </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"Keine attachbare Session „--list“"* ]]
}

# --- set -e is the launch's alone ----------------------------------------------------

@test "the menu survives a refused attach" {
  # e.g. run from inside a tmux pane. With -e for the whole script it would end here.
  one_session
  export ATTACH_RC=1
  run claude-remote-pick <<<$'1\nq'
  [ "$status" -eq 0 ]
  [ "$(cat "$ATTACH_LOG")" = "attach -t Projects-1" ]
  [ "$(grep -c 'Claude-Sessions:' <<<"$output")" -eq 2 ]
}

@test "the supervisor survives a failed birth of the anchor" {
  # With -e it would end, and with it the app that holds the Local Network grant.
  source "$REPO_ROOT/lib/claude-remote-lib.sh" # for CR_ANCHOR
  CR_TMUX="$(stub tmux-once "if [ \"\$1\" = new-session ] && [ ! -e '$BATS_TEST_TMPDIR/failed' ]; then touch '$BATS_TEST_TMPDIR/failed'; exit 1; fi
exec '$CR_REAL_TMUX' -f /dev/null -L '$CR_SOCKET' \"\$@\"")"
  export CR_TMUX
  CR_ANCHOR_INTERVAL=1 claude-remote-pick --supervise-anchor 3>&- &
  SUP_PID=$!
  cr_await 5 $CR_TMUX has-session -t "=$CR_ANCHOR"
  [ -e "$BATS_TEST_TMPDIR/failed" ]
}

# --- what the callers outside the script rely on --------------------------------------

@test "the restart recognises a supervisor started through the installed link" {
  # As the anchor app starts it. The process has to keep the link's name in its arguments.
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  mkdir "$BATS_TEST_TMPDIR/links"
  ln -s "$REPO_ROOT/bin/claude-remote-pick" "$BATS_TEST_TMPDIR/links/claude-remote-pick"
  CR_ANCHOR_INTERVAL=1 "$BATS_TEST_TMPDIR/links/claude-remote-pick" --supervise-anchor 3>&- &
  SUP_PID=$!
  cr_await 5 $CR_TMUX has-session -t "=$CR_ANCHOR"
  CR_PS=ps CR_PGREP="$(stub pgrep "echo $SUP_PID")"
  [ "$(_cr_supervisor_pids)" = "$SUP_PID" ]
}

@test "both names run under macOS' bash 3.2" {
  # The one the forced command's minimal PATH finds; the suite itself runs a newer one.
  [ -x /bin/bash ] || skip "no /bin/bash"
  run /bin/bash "$REPO_ROOT/bin/claude-remote-pick" <<<q # no session: an empty menu
  [ "$status" -eq 0 ]
  [[ "$output" == *"Claude-Sessions:"* ]]
  [[ "$output" != *"unbound"* ]]
  one_session
  run /bin/bash "$REPO_ROOT/bin/claude-remote-pick" <<<q
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABC-123"* ]]
  cd "$BATS_TEST_TMPDIR"
  run --separate-stderr /bin/bash "$REPO_ROOT/bin/claude-remote" --no-attach -l proj
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^proj-[0-9]+$ ]]
}

@test "without its library the program ends with exit 1 under both names" {
  mkdir "$BATS_TEST_TMPDIR/alone"
  cp "$REPO_ROOT/bin/claude-remote" "$BATS_TEST_TMPDIR/alone/claude-remote"
  ln -s claude-remote "$BATS_TEST_TMPDIR/alone/claude-remote-pick"
  for name in claude-remote claude-remote-pick; do
    run "$BATS_TEST_TMPDIR/alone/$name" --help
    [ "$status" -eq 1 ]
    [[ "$output" == *"claude-remote-lib.sh"* ]]
    [[ "$output" != *"Usage:"* ]]
  done
}
