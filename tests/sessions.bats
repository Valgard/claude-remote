bats_require_minimum_version 1.5.0 # run --separate-stderr
load helpers

setup() {
  cr_setup
  source "${REPO_ROOT}/lib/claude-remote-lib.sh"
}
teardown() { cr_teardown; }

# field <n>: the n-th tab-separated field of the one row `run` has printed.
field() { printf '%s\n' "$output" | cut -f"$1"; }
# Columns: 1 pid, 2 project, 3 status, 4 ctx%, 5 model, 6 task, 7 session id.

# --- what `claude agents --json` says -------------------------------------------------------

@test "cr_claude_sessions emits one row per running claude" {
  a_claude 84717 claude-remote busy sid-a
  a_claude 90001 demo idle sid-b
  run cr_claude_sessions
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == 84717$'\t'claude-remote$'\t'busy$'\t'*$'\t'sid-a ]]
  [[ "${lines[1]}" == 90001$'\t'demo$'\t'idle$'\t'*$'\t'sid-b ]]
}

@test "by default claude itself is asked, as: claude agents --json, without our stdin" {
  rm "$STUB_BIN/claude" # a link to the fixture, which stub would write through
  stub claude '[ "$*" = "agents --json" ] && [ -z "$(cat)" ] && echo "[{\"pid\": 84717}]"' >/dev/null
  unset CR_AGENTS
  source "$REPO_ROOT/lib/claude-remote-lib.sh"
  run cr_claude_sessions <<<'1'
  [ "$status" -eq 0 ]
  [ "$(field 1)" = 84717 ]
}

@test "cr_claude_sessions: a background session counts while its process runs" {
  a_claude 84717 claude-remote
  jq '. += [{kind: "background", id: "ab12", cwd: "/x/ended", state: "blocked"},
            {kind: "background", id: "cd34", cwd: "/x/jobs", pid: 90001}]' "$AGENTS_FIXTURE" >"$BATS_TEST_TMPDIR/more"
  AGENTS_FIXTURE="$BATS_TEST_TMPDIR/more" run cr_claude_sessions
  [ "$status" -eq 0 ]
  [ "$(field 2 | sort | tr '\n' ' ')" = 'claude-remote jobs ' ]
}

@test "cr_claude_sessions: a session without a pid is a failure, not one less" {
  # Left out without a word it would look as if it had ended.
  echo '[{"pid": 1}, {"processId": 2, "kind": "interactive"}]' >"$BATS_TEST_TMPDIR/odd"
  AGENTS_FIXTURE="$BATS_TEST_TMPDIR/odd" run cr_claude_sessions
  [ "$status" -eq 1 ]
  [[ "$output" == *"without a pid"* ]]
}

@test "cr_claude_sessions passes on why claude refuses to say" {
  CR_AGENTS="$(stub agents-off 'echo "disabled by a setting" >&2; exit 1')"
  run --separate-stderr cr_claude_sessions
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "disabled by a setting" ]
  # What it says besides an answer is no reason for anything.
  CR_AGENTS="$(stub agents-chatty 'echo "a new version is there" >&2; echo "[{\"pid\": 1}]"')"
  run --separate-stderr cr_claude_sessions
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "cr_claude_sessions does not depend on the directory, not even on one that is gone" {
  # claude does not start in a deleted one, as a shell in a removed worktree is.
  CR_AGENTS="$(stub agents-here "/bin/pwd -P >/dev/null 2>&1 || exit 1; echo '[{\"pid\": 1}]'")"
  mkdir "$BATS_TEST_TMPDIR/gone"
  cd "$BATS_TEST_TMPDIR/gone"
  rmdir "$BATS_TEST_TMPDIR/gone"
  run cr_claude_sessions
  [ "$status" -eq 0 ]
  [ "$(field 1)" = 1 ]
}

@test "cr_claude_sessions: no session is an answer, a failure is not" {
  no_claude
  run cr_claude_sessions
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  unset AGENTS_FIXTURE
  run cr_claude_sessions
  [ "$status" -eq 1 ]
  CR_AGENTS=/nonexistent run cr_claude_sessions
  [ "$status" -eq 1 ]
  # An answer that is no list of sessions: an older or newer claude.
  local odd
  for odd in '' 'no JSON' '{}' 'null'; do
    printf '%s' "$odd" >"$BATS_TEST_TMPDIR/odd"
    AGENTS_FIXTURE="$BATS_TEST_TMPDIR/odd" run cr_claude_sessions
    [ "$status" -eq 1 ]
  done
}

@test "cr_claude_sessions: an entry without a status, a session id or a directory keeps its columns" {
  # The Claude Code versions the Agent SDK bundles record no status.
  echo '[{"pid": 84717}]' >"$BATS_TEST_TMPDIR/bare"
  AGENTS_FIXTURE="$BATS_TEST_TMPDIR/bare" run cr_claude_sessions
  [ "$status" -eq 0 ]
  [ "$output" = 84717$'\t\t\t\t\t\t' ]
}

@test "cr_claude_sessions: no control character tears a row" {
  a_claude 84717 "$(printf 'ta\tb\nc\033d')" busy sid-a
  transcript sid-a "$(turn claude-opus-5-5 1000 "$(tool t1 Bash '{"description":"one\ttwo\nthree"}')")"
  run cr_claude_sessions
  [ "${#lines[@]}" -eq 1 ]
  [ "$(field 2)" = 'ta b c d' ]
  [ "$(field 6)" = 'Bash one two three' ]
  [ "$(field 7)" = sid-a ]
}

@test "cr_claude_sessions lists the newest session first" {
  echo '[{"pid":1,"startedAt":100},{"pid":3,"startedAt":300},{"pid":2,"startedAt":200},{"pid":4}]' >"$BATS_TEST_TMPDIR/ages"
  AGENTS_FIXTURE="$BATS_TEST_TMPDIR/ages" run cr_claude_sessions
  [ "$(field 1 | tr '\n' ' ')" = '3 2 1 4 ' ]
}

# --- context and model, from the transcript -------------------------------------------------

@test "context is what the last turn sent, cached or not, of the model's window" {
  a_claude 84717 demo idle sid-a
  transcript sid-a "$(turn claude-opus-5-5 900000)" \
    '{"type":"assistant","message":{"id":"m2","model":"claude-opus-5-5","content":[],"usage":{"input_tokens":1000,"cache_read_input_tokens":200000,"cache_creation_input_tokens":45000,"output_tokens":99999}}}'
  run cr_claude_sessions
  [ "$(field 4)" = 25 ]
  [ "$(field 5)" = claude-opus-5-5 ]
}

@test "context: the window follows the model, and a fuller one than 200k is a 1M one" {
  a_claude 84717 demo idle sid-a
  local model tokens want
  while read -r model tokens want; do
    transcript sid-a "$(turn "$model" "$tokens")"
    run cr_claude_sessions
    [ "$(field 4)" = "$want" ] || {
      echo "$model with $tokens: $(field 4), not $want" >&2
      return 1
    }
  done <<'EOF'
claude-opus-5-5 100000 10
claude-fable-5-2 100000 10
claude-sonnet-5-5 100000 10
claude-sonnet-5 100000 10
claude-haiku-5-5 100000 10
claude-opus-4-7 100000 10
claude-opus-4-8 100000 10
claude-some-later-one 100000 10
claude-opus-4-6 100000 50
claude-opus-4-1-20250805 100000 50
claude-opus-4-20250514 100000 50
claude-sonnet-4-6 100000 50
claude-sonnet-4-5-20250929 100000 50
claude-haiku-4-5-20251001 100000 50
claude-3-7-sonnet-20250219 100000 50
us.anthropic.claude-opus-4-6-v1 100000 50
claude-opus-4-6 250000 25
claude-opus-4-1@20250805 100000 50
claude-opus-4@20250514 100000 50
claude-opus-4 100000 50
claude-opus-4-10 100000 10
some-other-model 100000
EOF
}

@test "context: after a compaction it is what the compaction left, until the next turn" {
  a_claude 84717 demo idle sid-a
  local compacted='{"type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"auto","preTokens":770000,"postTokens":26000}}'
  transcript sid-a "$(turn claude-opus-5-5 770000)" "$compacted"
  run cr_claude_sessions
  [ "$(field 4)" = 3 ]
  [ "$(field 5)" = claude-opus-5-5 ]
  transcript sid-a "$(turn claude-opus-5-5 770000)" "$compacted" "$(turn claude-opus-5-5 50000)"
  run cr_claude_sessions
  [ "$(field 4)" = 5 ]
  # One that does not say what it left: unknown, not empty and not what was there before.
  transcript sid-a "$(turn claude-opus-5-5 770000)" "${compacted/postTokens/leftTokens}"
  run cr_claude_sessions
  [ "$(field 4)" = "" ]
  [ "$(field 5)" = claude-opus-5-5 ]
}

@test "context: neither an error Claude Code notes as an answer nor a subagent's turn counts" {
  a_claude 84717 demo idle sid-a
  transcript sid-a "$(turn claude-opus-5-5 300000)" \
    "$(turn claude-haiku-4-5 10000 | jq -c '.isSidechain = true')" \
    '{"type":"system","subtype":"compact_boundary","isSidechain":true,"compactMetadata":{"postTokens":9000}}' \
    "$(turn '<synthetic>' 0)"
  run cr_claude_sessions
  [ "$(field 4)" = 30 ]
  [ "$(field 5)" = claude-opus-5-5 ]
}

@test "context and model are empty, not zero, while nothing is known of them" {
  a_claude 84717 demo idle sid-a
  run cr_claude_sessions # no transcript
  [ "$(field 4)" = "" ]
  [ "$(field 5)" = "" ]
  transcript sid-a '{"type":"user","message":{"content":"hello"}}' # no turn yet
  run cr_claude_sessions
  [ "$(field 4)" = "" ]
  [ "$(field 7)" = sid-a ]
}

@test "context: a usage without the fields it goes by is unknown, not 0%" {
  a_claude 84717 demo idle sid-a
  local change
  for change in '= {prompt_tokens: 100000}' '|= del(.cache_read_input_tokens)' '= {}' '= null' '.input_tokens = 0' \
    '.input_tokens = "100000"'; do
    transcript sid-a "$(turn claude-opus-5-5 1 | jq -c ".message.usage $change" 2>/dev/null ||
      turn claude-opus-5-5 1 | jq -c ".message.usage$change")"
    run cr_claude_sessions
    [ "$(field 4)" = "" ] || {
      echo "usage $change: $(field 4)" >&2
      return 1
    }
    [ "$(field 7)" = sid-a ]
  done
}

@test "context: where the newest answer or compaction cannot be read, no older one stands in" {
  # It would look current. A resumed session keeps its old lines, so after a change of the
  # format it would do so for good.
  a_claude 84717 demo idle sid-a
  local newest new
  new="$(turn claude-opus-5-5 300000)"
  for newest in "$(jq -c '.message.usage = null' <<<"$new")" "${new/\"usage\"/\"tokenUsage\"}" \
    '{"type":"assistant","message":"x"}' \
    '{"type":"system","subtype":"compact_boundary","compactMetadata":"x"}' \
    '{"type":"system","subtype":"compact_boundary","compactMetadata":[30000]}' \
    '{"type":"system","subtype":"compact_boundary","compactMetadata":{"postTokens":0}}'; do
    transcript sid-a "$(turn claude-opus-5-5 500000)" "$newest"
    run cr_claude_sessions
    [ "$(field 7)" = sid-a ]
    [ "$(field 4)" = "" ] || {
      echo "$newest: $(field 4)" >&2
      return 1
    }
  done
  transcript sid-a "$(turn claude-opus-5-5 500000)" "${new/\"usage\":/\"usage\": }"
  run cr_claude_sessions
  [ "$(field 4)" = 30 ]
}

@test "one odd transcript or entry takes no other session's details along" {
  local odd
  for odd in '{"type":"assistant","message":"x","meta":{"usage":{}}}' '{"type":"user","message":"x"}' \
    '{"type":"assistant","message":{"id":"m","model":7,"usage":{"input_tokens":1},"content":[7]}}' \
    '{"type":"system","subtype":"compact_boundary","compactMetadata":"x"}' '["usage",{"usage":{}}]'; do
    no_claude
    a_claude 1 eins busy sid-a
    a_claude 2 zwei idle sid-b
    transcript sid-a "$(turn claude-sonnet-5-5 300000)" "$odd"
    transcript sid-b "$(turn claude-opus-5-5 100000)"
    run cr_claude_sessions
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == $'1\teins\tbusy\t'*$'\tsid-a' ]]
    [ "${lines[1]}" = $'2\tzwei\tidle\t10\tclaude-opus-5-5\t\tsid-b' ]
  done
  # The id is read line by line.
  echo '[{"pid":1,"sessionId":"a\nb"},{"pid":2,"sessionId":"sid-b","status":"idle"}]' >"$BATS_TEST_TMPDIR/odd"
  AGENTS_FIXTURE="$BATS_TEST_TMPDIR/odd" run cr_claude_sessions
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[1]}" = $'2\t\tidle\t10\tclaude-opus-5-5\t\tsid-b' ]
  echo '[{"pid":1,"startedAt":"today","cwd":7,"status":"waiting","waitingFor":{"a":1}},{"pid":2,"cwd":"/x/zwei"}]' >"$BATS_TEST_TMPDIR/odd"
  AGENTS_FIXTURE="$BATS_TEST_TMPDIR/odd" run cr_claude_sessions
  [ "$status" -eq 0 ]
  [ "$(field 1 | tr '\n' ' ')" = '1 2 ' ]
}

@test "the last turn is found behind what else is written meanwhile" {
  # Twelve tools side by side, and the copies of requests Claude Code notes after a compaction,
  # which hold tool results as well: 31 in a row were seen.
  a_claude 84717 demo idle sid-a
  local lines=() n
  for n in 1 2 3 4 5 6 7 8 9 10 11 12; do lines+=("$(turn claude-opus-5-5 300000 "$(tool "t$n" Read '{}')")"); done
  for n in 1 2 3 4 5 6 7 8 9 10 11; do lines+=("$(result "t$n")"); done
  for n in {1..31}; do lines+=("$(result t1 | jq -c '.type = "api-request-blob"')"); done
  transcript sid-a "${lines[@]}"
  run cr_claude_sessions
  [ "$(field 4)" = 30 ]
}

@test "a transcript with a NUL in it is read like any other" {
  a_claude 84717 demo idle sid-a
  transcript sid-a "$(turn claude-opus-5-5 300000)"
  printf '\0\n' >>"$CR_PROJECTS_DIR/demo/sid-a.jsonl"
  run cr_claude_sessions
  [ "$(field 4)" = 30 ]
}

@test "a transcript's torn last line costs nothing" {
  # One that is being written to right now ends in the middle of a line.
  a_claude 84717 demo idle sid-a
  transcript sid-a "$(turn claude-opus-5-5 300000)" "$(turn claude-opus-5-5 400000)"
  printf '{"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_to' >>"$CR_PROJECTS_DIR/demo/sid-a.jsonl"
  run cr_claude_sessions
  [ "$status" -eq 0 ]
  # The fragment may take the line before it along, so the turn before that has to do.
  [ "$(field 4)" = 40 ] || [ "$(field 4)" = 30 ]
}

@test "each session gets the values of its own transcript" {
  a_claude 1 eins idle sid-a
  a_claude 2 zwei idle sid-none
  a_claude 3 drei idle sid-c
  transcript sid-a "$(turn claude-opus-5-5 100000)"
  transcript sid-c "$(turn claude-sonnet-5-5 300000)"
  run cr_claude_sessions
  [ "${lines[0]}" = $'1\teins\tidle\t10\tclaude-opus-5-5\t\tsid-a' ]
  [ "${lines[1]}" = $'2\tzwei\tidle\t\t\t\tsid-none' ]
  [ "${lines[2]}" = $'3\tdrei\tidle\t30\tclaude-sonnet-5-5\t\tsid-c' ]
}

# --- the last column ------------------------------------------------------------------------

@test "a busy session names the tool that is running" {
  a_claude 84717 demo busy sid-a
  local input want
  while IFS='|' read -r tool input want; do
    transcript sid-a "$(turn claude-opus-5-5 1000 "$(tool t1 "$tool" "$input")")"
    run cr_claude_sessions
    [ "$(field 6)" = "$want" ] || {
      echo "$tool: '$(field 6)', not '$want'" >&2
      return 1
    }
  done <<'EOF'
Bash|{"command":"curl -H 'token: geheim'","description":"Fetch the page"}|Bash Fetch the page
Bash|{"command":"curl -H 'token: geheim'"}|Bash
Edit|{"file_path":"/x/src/main.rs"}|Edit main.rs
Grep|{"pattern":"TODO"}|Grep TODO
Weird|{"description":7}|Weird
EOF
}

@test "a busy session names the latest tool still running, and none that is done" {
  a_claude 84717 demo busy sid-a
  local one two
  one="$(turn claude-opus-5-5 1000 "$(tool t1 Read '{"file_path":"/x/one"}')")"
  two="$(turn claude-opus-5-5 1000 "$(tool t2 Read '{"file_path":"/x/two"}')")"
  transcript sid-a "$one" "$two"
  run cr_claude_sessions
  [ "$(field 6)" = "Read two" ]
  transcript sid-a "$one" "$two" "$(result t2)"
  run cr_claude_sessions
  [ "$(field 6)" = "Read one" ]
  transcript sid-a "$one" "$two" "$(result t2)" "$(result t1)"
  run cr_claude_sessions
  [ "$(field 6)" = "" ]
  # Both in one line, which is rare: the later one counts all the same.
  transcript sid-a "$(jq -c --argjson two "$two" '.message.content += $two.message.content' <<<"$one")"
  run cr_claude_sessions
  [ "$(field 6)" = "Read two" ]
  # A result that does not say whose it is ends none by name, so nothing is claimed.
  transcript sid-a "$one" "$(result t1 | jq -c 'del(.message.content[0].tool_use_id)')"
  run cr_claude_sessions
  [ "$(field 6)" = "" ]
}

@test "a tool an earlier answer left open is not taken for a running one" {
  a_claude 84717 demo busy sid-a
  transcript sid-a "$(turn claude-opus-5-5 1000 "$(tool t1 Read '{"file_path":"/x/one"}')")" \
    "$(turn claude-opus-5-5 2000 | jq -c '.message.id = "m2"')"
  run cr_claude_sessions
  [ "$(field 6)" = "" ]
}

@test "a tool left open before a new prompt is not taken for a running one" {
  # As a process leaves it that was ended in the middle of it and resumed since.
  a_claude 84717 demo busy sid-a
  transcript sid-a "$(turn claude-opus-5-5 1000 "$(tool t1 Read '{"file_path":"/x/one"}')")" \
    '{"type":"user","message":{"role":"user","content":"go on"}}'
  run cr_claude_sessions
  [ "$(field 6)" = "" ]
  [ "$(field 5)" = claude-opus-5-5 ]
}

@test "an idle session names no tool" {
  a_claude 84717 demo idle sid-a
  transcript sid-a "$(turn claude-opus-5-5 1000 "$(tool t1 Read '{"file_path":"/x/one"}')")"
  run cr_claude_sessions
  [ "$(field 6)" = "" ]
}

@test "a waiting session says what it waits for" {
  local reason want
  while IFS='|' read -r reason want; do
    no_claude
    a_claude 84717 demo waiting sid-a "$reason"
    run cr_claude_sessions
    [ "$(field 6)" = "$want" ] || {
      echo "$reason: '$(field 6)', not '$want'" >&2
      return 1
    }
  done <<'EOF'
permission prompt|wartet auf Freigabe
sandbox request|wartet auf Freigabe
worker request|wartet auf Freigabe
input needed|wartet auf Antwort
dialog open|Dialog offen
something new|something new
|
EOF
}
