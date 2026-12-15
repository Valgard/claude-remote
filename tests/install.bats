load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

@test "cr_ensure_line adds a leading newline when the file lacks a trailing one" {
  f="$(mktemp)"
  printf 'set -g default-command "zsh -l"' >"$f" # NO trailing newline
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_ensure_line "$f" 'setw -g aggressive-resize on'
  run cat "$f"
  [ "${lines[0]}" = 'set -g default-command "zsh -l"' ]
  [ "${lines[1]}" = 'setw -g aggressive-resize on' ]
}

@test "cr_ensure_line is idempotent (no duplicate on second call)" {
  f="$(mktemp)"
  printf 'setw -g aggressive-resize on\n' >"$f"
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_ensure_line "$f" 'setw -g aggressive-resize on'
  run grep -c 'aggressive-resize' "$f"
  [ "$output" = "1" ]
}

@test "cr_ensure_line creates the file when it does not exist" {
  f="$(mktemp -u)" # non-existent path
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  cr_ensure_line "$f" 'setw -g aggressive-resize on'
  run cat "$f"
  [ "$output" = 'setw -g aggressive-resize on' ]
}

@test "cr_ensure_line refuses an empty line instead of appending blanks" {
  f="$(mktemp)"
  printf 'setw -g aggressive-resize on\n' >"$f"
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
  # A caller whose $(…) failed passes "" — appending that would add one blank
  # line per install run, forever, and never match on the next check.
  run cr_ensure_line "$f" ""
  [ "$status" -ne 0 ]
  [ "$(wc -l <"$f")" -eq 1 ]
}

@test "install.sh gates the ctrl-z binding on cr_tmux_ctrl_z_state" {
  # Not a grep for the function name — install.sh's comments mention it too, so
  # that would pass with the real call deleted. Check the executable line.
  run grep -vE '^[[:space:]]*#' "${CR_REPO}/install.sh"
  echo "$output" | grep -q 'cr_tmux_ctrl_z_state'
  echo "$output" | grep -q 'cr_ensure_line "$TMUX_CONF" "$CTRL_Z_LINE"'
}

@test "install.sh links both names" {
  # The second one looks redundant next to a symlink in bin/, but the iPad key's forced
  # command and the anchor app call it by this path.
  run grep -vE '^[[:space:]]*#' "${CR_REPO}/install.sh"
  for name in claude-remote claude-remote-pick; do
    grep -qxF "ln -sf \"\${HERE}/bin/$name\" \"\${BIN_DIR}/$name\"" <<<"$output"
  done
}

# run_install: the real install.sh against a home of its own, without a compiler (so it
# builds and signs nothing) and with the launchctl of the test.
run_install() {
  mkdir -p "$BATS_TEST_TMPDIR/home"
  run env HOME="$BATS_TEST_TMPDIR/home" CR_CLANG=/nicht/da "$CR_REPO/install.sh"
}

@test "install.sh enables the anchor's agent and loads it, also when the old one lingers" {
  # bootout returns before launchd has let go of the old one, so the first load may fail.
  stub launchctl "echo \"\$1\" >>'$BATS_TEST_TMPDIR/calls'
[ \"\$1\" != bootstrap ] || [ \"\$(grep -c bootstrap '$BATS_TEST_TMPDIR/calls')\" -gt 1 ] || { echo 'Bootstrap failed: 5: Input/output error' >&2; exit 5; }" >/dev/null
  run_install
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ' ' <"$BATS_TEST_TMPDIR/calls")" = "bootout enable bootstrap bootstrap " ]
  [[ "$output" != *"nicht laden"* ]]
  [ -f "$CR_ANCHOR_PLIST" ]
  [ -L "$BATS_TEST_TMPDIR/home/.local/bin/claude-remote-pick" ]
}

@test "install.sh says so when the anchor's agent cannot be loaded" {
  stub launchctl "[ \"\$1\" != bootstrap ] || { echo 'Bootstrap failed: 5: Input/output error' >&2; exit 5; }" >/dev/null
  stub sleep : >/dev/null
  run_install
  [ "$status" -eq 0 ] # the rest is installed
  [[ "$output" == *"Anchor-Agent ließ sich nicht laden: Bootstrap failed: 5"* ]]
  [[ "$output" == *"Installed claude-remote"* ]]
}

@test "sign-tmux machinery is gone" {
  [ ! -e "${CR_REPO}/bin/cr-sign-tmux" ]
  ! grep -q "sign-tmux" "${CR_REPO}/Makefile"
  ! grep -q "cr-sign-tmux" "${CR_REPO}/install.sh"
}
