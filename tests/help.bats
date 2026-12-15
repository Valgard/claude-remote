bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "claude-remote-pick --help and -h print the usage on stdout and never ask for the sessions" {
  # A help that falls through into the menu (or comes after its query) leaves the mark.
  cr_agents_spy
  for flag in --help -h; do
    # </dev/null: a fall-through into the numbered menu reads EOF and quits, not hangs.
    run --separate-stderr claude-remote-pick "$flag" </dev/null
    [ "$status" -eq 0 ]
    # stdout, so `--help | less` pages it.
    [[ "$output" == "Usage: claude-remote "* ]]
    [ -z "$stderr" ]
    [ ! -e "$AGENTS_SPY_MARK" ]
  done
}

@test "claude-remote --help and -h print the usage on stdout and start nothing" {
  # A closed port makes the wrapper's sshd heads-up due on every host, so a help reached
  # only after it leaves stderr non-empty, also where Remote Login is on.
  export CR_SSH_PORT=1
  for flag in --help -h; do
    # </dev/null: a fall-through into the launch fails at once instead of attaching to
    # the terminal of a run outside tmux.
    run --separate-stderr claude-remote "$flag" </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: claude-remote "* ]]
    [ -z "$stderr" ]
  done
  # After another option as well.
  run --separate-stderr claude-remote --no-attach -l x --help </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == "Usage: claude-remote "* ]]
  # A launch would have started the test's tmux server; 1 means tmux ran and found none.
  run $CR_TMUX has-session
  [ "$status" -eq 1 ]
}

@test "the help and the code name the same long flags" {
  # In whatever form the code tests them, e.g. --label=*) or [[ =~ ]], which the case labels
  # below miss; and the help names none that is gone.
  long() { grep -oE -- '--[[:alnum:]][-_[:alnum:]]*' | sort -u; }
  # Comments and the usage text aside. --resume is claude's, named in a hint.
  code="$(sed -e '/^usage() {/,/^}/d' -e '/^ *#/d' "$REPO_ROOT/bin/claude-remote" | long | grep -vx -- --resume)"
  help="$(claude-remote --help </dev/null | long)"
  grep -qx -- --supervise-anchor <<<"$code"
  [ "$code" = "$help" ] || {
    diff <(echo "$code") <(echo "$help") >&2
    return 1
  }
}

@test "--help names every flag of a case label, the short ones too" {
  bin="$REPO_ROOT/bin/claude-remote"
  # The case labels made of flags alone, e.g. `-a | --attach)`.
  labels="$(grep -oE '^ *-[-[:alnum:]]*( \| -[-[:alnum:]]+)*\)' "$bin")"
  flags="$(grep -oE -- '-[-[:alnum:]]+' <<<"$labels" | grep -vx -- -- | sort -u)"
  # The extraction reads single and joined labels, of the launch and of the actions.
  for flag in -h --help -a --attach -l --label --no-attach --pick --supervise-anchor; do
    grep -qx -- "$flag" <<<"$flags"
  done
  run claude-remote --help </dev/null
  [ "$status" -eq 0 ]
  while IFS= read -r flag; do
    # As a whole word: -a must not pass merely because --attach contains it.
    grep -qE -- "(^|[^-[:alnum:]])${flag}([^-[:alnum:]]|$)" <<<"$output" || {
      echo "not in --help: $flag" >&2
      return 1
    }
  done <<<"$flags"
}
