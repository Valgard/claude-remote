load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

LIB="${REPO_ROOT}/lib/claude-remote-lib.sh"

# --- numbered menu ---

@test "cr_pick_numbered maps a numeric choice to the session key" {
  run bash -c "source '$LIB'; printf '1\n' | cr_pick_numbered '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = "sess-one" ]
}

@test "cr_pick_numbered: q returns __QUIT__" {
  run bash -c "source '$LIB'; printf 'q\n' | cr_pick_numbered '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__QUIT__" ]
}

@test "cr_pick_numbered: the new-session index returns __NEW__" {
  # one session -> new-session entry is index 2
  run bash -c "source '$LIB'; printf '2\n' | cr_pick_numbered '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__NEW__" ]
}

@test "cr_pick_numbered: an out-of-range choice returns __NONE__ (redraw)" {
  run bash -c "source '$LIB'; printf '99\n' | cr_pick_numbered '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__NONE__" ]
}

@test "cr_pick_numbered: with no sessions, choice 1 is the new-session entry" {
  run bash -c "source '$LIB'; printf '1\n' | cr_pick_numbered '' 2>/dev/null"
  [ "$output" = "__NEW__" ]
}

@test "cr_pick_numbered: r returns __RELOAD__ (refresh the list)" {
  run bash -c "source '$LIB'; printf 'r\n' | cr_pick_numbered '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__RELOAD__" ]
}

@test "cr_pick_numbered: k<n> returns __KILL__<TAB>session for entry n" {
  run bash -c "source '$LIB'; printf 'k2\n' | cr_pick_numbered '' \$'sess-one\tproj one' \$'sess-two\tproj two' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = $'__KILL__\tsess-two' ]
}

@test "cr_pick_numbered: k<n> out of range returns __NONE__ (redraw)" {
  run bash -c "source '$LIB'; printf 'k99\n' | cr_pick_numbered '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__NONE__" ]
}

# --- fzf path (real fzf interaction is manual; here we stub fzf to test mapping) ---

@test "cr_pick_fzf maps the fzf-selected line to its session key" {
  stub="$(mktemp -d)"
  # With --expect, fzf prints the pressed key on line 1 (empty for plain Enter),
  # then the selected line. Emit an empty key line, then the sess-two candidate.
  cat >"$stub/fzf" <<'STUB'
#!/bin/bash
printf '\n'
grep -m1 'sess-two' || true
STUB
  chmod +x "$stub/fzf"
  export PATH="$stub:$PATH"
  run bash -c "source '$LIB'; cr_pick_fzf '' \$'sess-one\tproj one' \$'sess-two\tproj two' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = "sess-two" ]
}

@test "cr_pick_fzf returns __QUIT__ when fzf is cancelled" {
  stub="$(mktemp -d)"
  printf '#!/bin/bash\nexit 130\n' >"$stub/fzf"
  chmod +x "$stub/fzf"
  export PATH="$stub:$PATH"
  run bash -c "source '$LIB'; cr_pick_fzf '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__QUIT__" ]
}

@test "cr_pick_fzf returns __RELOAD__ when the reload key is pressed" {
  stub="$(mktemp -d)"
  # --expect reports the reload key on line 1 with no selection following.
  printf '#!/bin/bash\nprintf '\''ctrl-r\\n'\''\n' >"$stub/fzf"
  chmod +x "$stub/fzf"
  export PATH="$stub:$PATH"
  run bash -c "source '$LIB'; cr_pick_fzf '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__RELOAD__" ]
}

@test "cr_pick_fzf returns __KILL__<TAB>session when the kill key is pressed" {
  stub="$(mktemp -d)"
  # --expect reports ctrl-x on line 1, then the highlighted line.
  cat >"$stub/fzf" <<'STUB'
#!/bin/bash
printf 'ctrl-x\n'
grep -m1 'sess-two' || true
STUB
  chmod +x "$stub/fzf"
  export PATH="$stub:$PATH"
  run bash -c "source '$LIB'; cr_pick_fzf '' \$'sess-one\tproj one' \$'sess-two\tproj two' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = $'__KILL__\tsess-two' ]
}

@test "cr_pick_fzf ignores the kill key on the new-session entry (__NONE__)" {
  stub="$(mktemp -d)"
  # ctrl-x while the synthetic __NEW__ line is highlighted must not kill it.
  cat >"$stub/fzf" <<'STUB'
#!/bin/bash
printf 'ctrl-x\n'
grep -m1 '__NEW__' || true
STUB
  chmod +x "$stub/fzf"
  export PATH="$stub:$PATH"
  run bash -c "source '$LIB'; cr_pick_fzf '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$output" = "__NONE__" ]
}

@test "cr_pick_numbered: the end of the input is a status, not only a token" {
  # With a dead stderr bash 3.2 keeps the menu in its buffer and prints it in front of the
  # token, which then matches none.
  for sh in /bin/bash bash; do
    run "$sh" -c "source '$LIB'; exec 2</dev/null; cr_pick_numbered '' \$'a\tA' </dev/null"
    [ "$status" -eq 1 ]
  done
}

@test "cr_pick_numbered: s returns __RESTART__ (restart the server)" {
  run bash -c "source '$LIB'; echo s | cr_pick_numbered '' \$'a\tA' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = "__RESTART__" ]
}

@test "cr_pick_numbered lists the restart entry" {
  run bash -c "source '$LIB'; echo q | cr_pick_numbered '' \$'a\tA' 2>&1 >/dev/null"
  [[ "$output" == *"s) Server neu starten (alle Sessions)"* ]]
}

@test "cr_pick_fzf returns __RESTART__ when the restart key is pressed" {
  stub="$(mktemp -d)"
  printf '#!/bin/bash\nprintf '\''ctrl-t\\n'\''\n' >"$stub/fzf"
  chmod +x "$stub/fzf"
  export PATH="$stub:$PATH"
  run bash -c "source '$LIB'; cr_pick_fzf '' \$'sess-one\tproj one' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = "__RESTART__" ]
}
