load helpers

setup() { cr_setup; }
teardown() { cr_teardown; }

LIB="${REPO_ROOT}/lib/claude-remote-lib.sh"

@test "cr_format_rows (plain): glyph, name #pid, ctx%, short model; raw status/model gone" {
  joined="$(printf 'S\tclaude-remote-84717\t84717\tclaude-remote\tbusy\t49\tclaude-opus-4-8\tdoing things\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "$status" -eq 0 ]
  # the attach key (column 1) stays the full session name
  [ "${lines[0]%%$'\t'*}" = "claude-remote-84717" ]
  [[ "${lines[0]}" == *"►"* ]]
  [[ "${lines[0]}" == *"claude-remote #84717"* ]]
  [[ "${lines[0]}" == *"49%"* ]]
  [[ "${lines[0]}" == *"opus"* ]]
  # the verbose model and the status word are not shown
  [[ "${lines[0]}" != *"claude-opus-4-8"* ]]
  [[ "${lines[0]}" != *"busy"* ]]
}

@test "cr_format_rows: status maps to a glyph, an unknown one to a dot" {
  joined="$(printf 'S\ta-1\t1\ta\t%s\t10\topus\tT\n' busy waiting idle "" new)"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows | cut -f2 | cut -d' ' -f1 | tr '\n' ' '" _ "$joined"
  [ "$output" = "► ◐ ○ · · " ]
}

@test "cr_format_rows: unknown context and model show a dash each, and stay aligned" {
  # 0% would claim to know that the context is empty.
  joined="$(printf 'S\ta-1\t1\ta\tidle\t\t\tT\nS\tb-2\t2\tb\tidle\t0\topus\tT\nS\tc-3\t3\tc\tidle\t100\topus\tT\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "${lines[0]#*$'\t'}" = "○ a #1    — —      T" ]
  [ "${lines[1]#*$'\t'}" = "○ b #2   0% opus   T" ]
  [ "${lines[2]#*$'\t'}" = "○ c #3 100% opus   T" ]
  run bash -c "source '$LIB'; export CR_COLOR=1; printf '%s\n' \"\$1\" | cr_format_rows | sed \$'s/\033\\[[0-9;]*m//g'" _ "$joined"
  [ "${lines[0]#*$'\t'}" = "○ a #1    — —      T" ]
}

@test "cr_format_rows (CR_COLOR=1): a waiting session stands out, an unknown context does not" {
  joined="$(printf 'S\ta-1\t1\ta\twaiting\t\t\tT\n')"
  run bash -c "source '$LIB'; export CR_COLOR=1; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "${lines[0]#*$'\t'}" = $'\033[33m◐\033[0m a \033[2m#1\033[0m    — —      T' ]
}

@test "cr_format_rows (plain) emits no ANSI escape codes" {
  joined="$(printf 'S\tcr-7\t7\tcr\tbusy\t49\topus\ttask\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [[ "$output" != *$'\033['* ]]
}

@test "cr_format_rows (CR_COLOR=1) emits ANSI for glyph/ctx and dims the pid" {
  joined="$(printf 'S\tcr-7\t7\tcr\tbusy\t49\topus\ttask\n')"
  run bash -c "source '$LIB'; export CR_COLOR=1; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  # green (active status + ctx<50) and dim (pid) codes present
  [[ "$output" == *$'\033[32m'* ]]
  [[ "$output" == *$'\033[2m'* ]]
  # visible text survives (a dim code sits between the name and "#pid", so the
  # contiguous "cr #7" is intentionally split — check the parts)
  [[ "$output" == *"49%"* ]]
  [[ "$output" == *"cr"* ]]
  [[ "$output" == *"#7"* ]]
}

@test "cr_format_rows adds no padding behind a model wider than its column" {
  joined="$(printf 'S\ta-1\t1\ta\tidle\t10\tclaude-fable-5-2\tTASK\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "${lines[0]#*$'\t'}" = "○ a #1  10% claude-fable-5-2 TASK" ]
}

@test "cr_format_rows aligns the task behind an unknown model" {
  # awk pads %-6s by bytes, and the dash for "no model" has three of them.
  joined="$(printf 'S\ta-1\t1\ta\tidle\t10\t\tTASK\nS\tb-2\t2\tb\tidle\t10\topus\tTASK\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "${lines[0]#*$'\t'}" = "○ a #1  10% —      TASK" ]
  [ "${lines[1]#*$'\t'}" = "○ b #2  10% opus   TASK" ]
}

@test "cr_format_rows shows the live project over the frozen tmux session name" {
  # A worktree session: launched from .../core_keeper (so the tmux name froze as
  # "core_keeper-64023"), but claude actually runs in the drill-in-row-model
  # worktree — which is what Claude Code reports as its directory.
  joined="$(printf 'S\tcore_keeper-64023\t64023\tdrill-in-row-model\tbusy\t33\topus\ttask\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "$status" -eq 0 ]
  # attach key (column 1) is untouched — it stays the real tmux session name
  [ "${lines[0]%%$'\t'*}" = "core_keeper-64023" ]
  [[ "${lines[0]}" == *"drill-in-row-model #64023"* ]]
  [[ "${lines[0]}" != *"core_keeper #64023"* ]]
}

@test "cr_format_rows falls back to the tmux name when there is no project" {
  joined="$(printf 'S\tmylabel-7\t7\t\tbusy\t10\topus\ttask\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == *"mylabel #7"* ]]
}

@test "cr_format_rows keeps the ctx% column aligned when one project name is long" {
  # realistic 5-digit pids: "drill-in-row-model #64023" is 25 chars and overflows
  # the old fixed 22-wide column, pushing this row's ctx% out of the others' flush
  joined="$(printf 'S\ta-20397\t20397\tshort\tbusy\t10\topus\tt\nS\tb-64023\t64023\tdrill-in-row-model\tbusy\t20\topus\tt\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "$status" -eq 0 ]
  a="${lines[0]#*$'\t'}"; b="${lines[1]#*$'\t'}"
  # everything up to the first '%' must be the same width in both rows
  pa="${a%%"%"*}"; pb="${b%%"%"*}"
  [ "${#pa}" -eq "${#pb}" ]
}

@test "cr_format_rows caps an absurdly long project name instead of crushing the row" {
  long="a-really-absurdly-long-worktree-branch-name-that-goes-on-and-on-and-on"
  joined="$(printf 'S\tx-1\t1\t%s\tbusy\t10\topus\tt\n' "$long")"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" != *"$long"* ]]
  [[ "${lines[0]}" == *"…"* ]]
  # the attach key is never truncated
  [ "${lines[0]%%$'\t'*}" = "x-1" ]
}

# Column alignment is measured on rendered COLUMNS, not bytes.
#
# Each case asserts the ellipsis is actually present. That is not decoration: these
# fixtures only exercise the truncation path while they exceed the name cap, and
# raising that cap (24 -> 38 once already) silently turned all of them into no-ops
# that still passed. The guard makes such a change fail loudly instead.
@test "cr_format_rows keeps ctx% aligned when one name is truncated" {
  long="abcdefghijklmnopqrstuvwxyz-0123456789-und-noch-viel-weiter"
  joined="$(printf 'S\ta-20397\t20397\tshort\tbusy\t10\topus\tt\nS\tb-64023\t64023\t%s\tbusy\t20\topus\tt\n' "$long")"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [[ "${lines[1]}" == *"…"* ]]   # guard: the fixture must still be truncated
  a="${lines[0]#*$'\t'}"; b="${lines[1]#*$'\t'}"
  pa="${a%%"%"*}"; pb="${b%%"%"*}"
  [ "${#pa}" -eq "${#pb}" ]
}

@test "cr_format_rows keeps ctx% aligned for a multibyte name" {
  joined="$(printf 'S\ta-20397\t20397\tabcdefghij\tbusy\t10\topus\tt\nS\tb-64023\t64023\tÄÖÜßäöüßäö\tbusy\t20\topus\tt\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  a="${lines[0]#*$'\t'}"; b="${lines[1]#*$'\t'}"
  pa="${a%%"%"*}"; pb="${b%%"%"*}"
  [ "${#pa}" -eq "${#pb}" ]
}

@test "cr_format_rows truncates on characters, so the output stays valid UTF-8" {
  joined="$(printf 'S\tx-1\t1\tGrößenänderung-Ümläute-und-noch-viel-mehr-Text-dahinter\tbusy\t10\topus\tt\n')"
  run bash -c "source '$LIB'; printf '%s\n' \"\$1\" | cr_format_rows" _ "$joined"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == *"…"* ]]   # guard: the fixture must still be truncated
  printf '%s\n' "$output" | iconv -f UTF-8 -t UTF-8 >/dev/null
}

@test "cr_format_rows (CR_COLOR=1) aligns ctx% too, ignoring the escape codes" {
  long="abcdefghijklmnopqrstuvwxyz-0123456789-und-noch-viel-weiter"
  joined="$(printf 'S\ta-20397\t20397\tshort\tbusy\t10\topus\tt\nS\tb-64023\t64023\t%s\tbusy\t20\topus\tt\n' "$long")"
  run bash -c "source '$LIB'; export CR_COLOR=1; printf '%s\n' \"\$1\" | cr_format_rows | sed \$'s/\033\\[[0-9;]*m//g'" _ "$joined"
  [[ "${lines[1]}" == *"…"* ]]   # guard: the fixture must still be truncated
  a="${lines[0]#*$'\t'}"; b="${lines[1]#*$'\t'}"
  pa="${a%%"%"*}"; pb="${b%%"%"*}"
  [ "${#pa}" -eq "${#pb}" ]
}
