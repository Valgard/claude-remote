bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "claude-remote-pick --help and -h print the usage on stderr and query nothing" {
  # A spy in abtop's place: the menu queries abtop before anything else, so a help
  # that falls through into it (or comes after the query) leaves the mark behind.
  spy="$BATS_TEST_TMPDIR/abtop-spy"
  printf '#!/bin/sh\ntouch "%s.called"\nexit 1\n' "$spy" >"$spy"
  chmod +x "$spy"
  export CR_ABTOP="$spy"
  for flag in --help -h; do
    # </dev/null: a fall-through into the numbered menu reads EOF and quits, not hangs.
    run --separate-stderr claude-remote-pick "$flag" </dev/null
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [[ "$stderr" == *"Usage: claude-remote-pick"* ]]
    [ ! -e "$spy.called" ]
  done
}

@test "claude-remote-pick --help names every flag the picker dispatches on" {
  bin="$BATS_TEST_DIRNAME/../bin/claude-remote-pick"
  dispatch='"\$\{1:-\}" = "-[-[:alnum:]]+"'
  flags="$(grep -oE "$dispatch" "$bin" | sed -E 's/.*= "(.*)"/\1/' | sort -u)"
  # Every ${1:-} in the bin must be a dispatch the extraction read, so a flag tested in
  # another form ([[ ]], case) fails here instead of dropping out of the check.
  [ "$(grep -o '\${1:-}' "$bin" | wc -l)" -eq "$(grep -oE "$dispatch" "$bin" | wc -l)" ]
  # And the extraction reads short flags at all.
  grep -qx -- -h <<<"$flags"
  grep -qx -- --help <<<"$flags"
  run claude-remote-pick --help </dev/null
  [ "$status" -eq 0 ]
  while IFS= read -r flag; do
    # As a whole word: -a must not pass merely because --attach contains it.
    grep -qE -- "(^|[^-[:alnum:]])${flag}([^-[:alnum:]]|$)" <<<"$output" || {
      echo "not in --help: $flag" >&2
      return 1
    }
  done <<<"$flags"
}
