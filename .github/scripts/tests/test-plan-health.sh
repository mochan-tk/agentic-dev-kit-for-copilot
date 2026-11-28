#!/usr/bin/env bash
# Offline regression suite for plan-health.sh (read-only Epic closeout sensor).
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
# shellcheck source=/dev/null
. "$HERE/lib.sh"

SENSOR="$ROOT/.github/skills/plan-management/scripts/plan-health.sh"
printf '# interpreter: BASH=%s BASH_VERSION=%s; all plan-health children use this executable\n' "$BASH" "$BASH_VERSION"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/plan-health-test.XXXXXX")" || {
  echo "fatal: mktemp failed" >&2
  exit 2
}
[[ -n "${WORK:-}" && -d "$WORK" ]] || {
  echo "fatal: invalid temporary directory" >&2
  exit 2
}
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/empty-bin" "$WORK/home" "$WORK/fixtures" || exit 2
: > "$WORK/all-calls.log" || exit 2
: > "$WORK/all-output.log" || exit 2

cat > "$WORK/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$ALL_CALLS"
printf '%s\n' "$*" >> "$FIXTURES/case-calls.log"

unexpected() {
  printf '%s\n' "$*" >> "$UNEXPECTED_LOG"
  echo "unexpected gh command: $*" >&2
  exit 64
}

if [[ "$#" -ne 6 || "$1" != "api" || "$3" != "--paginate" || "$4" != "--slurp" || "$5" != "--method" || "$6" != "GET" ]]; then
  unexpected "$@"
fi

endpoint="$2"
prefix="repos/$EXPECTED_REPO/"
case "$endpoint" in
  "${prefix}issues?state=open&labels=type:epic&per_page=100")
    file="$FIXTURES/epics.json"
    ;;
  "${prefix}issues/"*"/sub_issues?per_page=100")
    rest="${endpoint#"${prefix}issues/"}"
    num="${rest%/sub_issues?per_page=100}"
    [[ "$num" =~ ^[1-9][0-9]*$ ]] || unexpected "$@"
    file="$FIXTURES/sub-$num.json"
    ;;
  "${prefix}issues/"*"/comments?per_page=100")
    rest="${endpoint#"${prefix}issues/"}"
    num="${rest%/comments?per_page=100}"
    [[ "$num" =~ ^[1-9][0-9]*$ ]] || unexpected "$@"
    file="$FIXTURES/comments-$num.json"
    ;;
  *)
    unexpected "$@"
    ;;
esac

if [[ -f "$file.fail" ]]; then
  printf '{"message":"simulated API error","status":"500"}\n'
  echo "gh: HTTP 500: Internal Server Error" >&2
  exit 1
fi
[[ -f "$file" ]] || unexpected "missing fixture for $endpoint"
cat "$file"
MOCK
chmod +x "$WORK/bin/gh" || exit 2
SHIM_RESOLVED="$(env -i PATH="$WORK/bin:$PATH" "$BASH" -c 'command -v gh')" || exit 2
[[ "$SHIM_RESOLVED" == "$WORK/bin/gh" ]] || {
  echo "fatal: gh did not resolve to offline shim ($SHIM_RESOLVED)" >&2
  exit 2
}

setup_case() {
  [[ -n "${WORK:-}" && -d "$WORK/fixtures" ]] || exit 2
  find "$WORK/fixtures" -type f -delete || exit 2
  : > "$WORK/fixtures/case-calls.log" || exit 2
  printf '[[]]\n' > "$WORK/fixtures/epics.json" || exit 2
}

run_sensor() {
  local expected_repo="fixture/repo"
  local use_path="$WORK/bin:$PATH"
  if [[ "${1:-}" == "--expect-default-repo" ]]; then
    expected_repo="{owner}/{repo}"
    shift
  elif [[ "${1:-}" == "--no-gh-path" ]]; then
    use_path="$WORK/empty-bin"
    shift
  fi
  RC=0
  env -i PATH="$use_path" HOME="$WORK/home" GH_CONFIG_DIR="$WORK/home" \
    FIXTURES="$WORK/fixtures" EXPECTED_REPO="$expected_repo" \
    ALL_CALLS="$WORK/all-calls.log" UNEXPECTED_LOG="$WORK/unexpected.log" \
    "$BASH" "$SENSOR" "$@" > "$WORK/out" 2> "$WORK/err" || RC=$?
  OUT="$(cat "$WORK/out")"
  ERR="$(cat "$WORK/err")"
  CASE_CALLS="$(wc -l < "$WORK/fixtures/case-calls.log" | tr -d ' ')"
  if [[ -s "$WORK/out" ]]; then
    cat "$WORK/out" >> "$WORK/all-output.log"
  fi
  if [[ -s "$WORK/err" ]]; then
    cat "$WORK/err" >> "$WORK/all-output.log"
  fi
  if [[ -f "$WORK/unexpected.log" ]]; then
    t_fail "gh shim rejected unexpected invocation"
    sed 's/^/    # /' "$WORK/unexpected.log"
  fi
}

assert_case() {
  local name="$1"
  shift
  if "$@"; then
    t_ok "$name"
  else
    t_fail "$name (rc=$RC calls=$CASE_CALLS)"
    {
      if [[ -n "$OUT" ]]; then printf 'stdout:\n%s\n' "$OUT"; fi
      if [[ -n "$ERR" ]]; then printf 'stderr:\n%s\n' "$ERR"; fi
    } | sed 's/^/    # /'
  fi
}

assert_stdout_exact() {
  local name="$1" want="$2"
  printf '%s\n' "$want" > "$WORK/want"
  assert_case "$name" cmp -s "$WORK/want" "$WORK/out"
}

assert_uncheckable() {
  local label="$1" pattern="$2"
  run_sensor -R fixture/repo
  assert_case "$label: exits 3" test "$RC" -eq 3
  assert_case "$label: stdout is empty" test ! -s "$WORK/out"
  assert_case "$label: stderr carries UNCHECKABLE diagnostic" grep -Eq "^plan-health: UNCHECKABLE - .*($pattern)" "$WORK/err"
}

not_grep_q() { ! grep -q -- "$1" "$2"; }
not_grep_qi() { ! grep -qi -- "$1" "$2"; }
not_grep_eq() { ! grep -Eq -- "$1" "$2"; }
not_grep_ev() { ! grep -Ev -- "$1" "$2" >/dev/null; }
not_grep_ie() { ! grep -iE -- "$1" "$2" >/dev/null; }
help_has_required_terms() {
  grep -q -- "GET" "$1" &&
    grep -q -- "## Epic closeout: " "$1" &&
    grep -q -- '\[no-auto-close\]' "$1" &&
    grep -q -- "sub-issue" "$1" &&
    grep -Eq '^[[:space:]]*0[[:space:]]' "$1" &&
    grep -Eq '^[[:space:]]*1[[:space:]]' "$1" &&
    grep -Eq '^[[:space:]]*2[[:space:]]' "$1" &&
    grep -Eq '^[[:space:]]*3[[:space:]]' "$1"
}

# ---------------------------------------------------------------------------
# AC1-01: trial-shaped Epic (1/1 sub-issues closed as completed, unchecked
# ### Success criteria and ## Deferred from onboarding items, 0 comments)
# ---------------------------------------------------------------------------
setup_case
jq -n '[[{
  id: 101,
  number: 1,
  state: "open",
  comments: 0,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1, completed: 1, percent_completed: 100},
  body: ("State: Decomposed 2026-10-31 phase 1 -> Task #3\n\n" +
    "### Success criteria\n" +
    "- [ ] Criterion alpha verified\n" +
    "- [ ] Criterion beta documented\n" +
    "- [ ] Criterion gamma signed off\n\n" +
    "## Deferred from onboarding\n" +
    "- [ ] Deferred item 1\n" +
    "- [ ] Deferred item 2\n" +
    "- [ ] Deferred item 3\n" +
    "- [ ] Deferred item 4\n")
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[{
  id: 201,
  number: 3,
  state: "closed",
  state_reason: "completed",
  closed_at: "2026-10-31T10:00:00Z",
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-1.json"
printf '[[]]\n' > "$WORK/fixtures/comments-1.json"

run_sensor -R fixture/repo
WANT_AC01="Epic #1 (open; 1/1 sub-issues closed; closeout: missing)
  disposition required - Success criteria: Criterion alpha verified
  disposition required - Success criteria: Criterion beta documented
  disposition required - Success criteria: Criterion gamma signed off
  disposition required - Deferred from onboarding: Deferred item 1
  disposition required - Deferred from onboarding: Deferred item 2
  disposition required - Deferred from onboarding: Deferred item 3
  disposition required - Deferred from onboarding: Deferred item 4
plan-health: FLAGGED - 1 of 1 open Epic(s) wrap-up eligible without a fresh closeout record.
Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues."
assert_case "AC1-01 trial-shaped Epic: exits 1" test "$RC" -eq 1
assert_case "AC1-01 trial-shaped Epic: stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-01 trial-shaped Epic: exact flagged output" test "$OUT" = "$WANT_AC01"

# ---------------------------------------------------------------------------
# AC1-02: fresh closeout (created_at > max(closed_at), and == boundary)
# ---------------------------------------------------------------------------
setup_case
jq -n '[[{
  id: 102,
  number: 1,
  state: "open",
  comments: 1,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 2},
  body: "### Success criteria\n- [ ] Item A\n"
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[
  {id: 201, number: 2, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"},
  {id: 202, number: 3, state: "closed", state_reason: "completed", closed_at: "2026-10-31T12:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}
]]' > "$WORK/fixtures/sub-1.json"
jq -n '[[{
  id: 301,
  body: "## Epic closeout: Phase 1 verified\n\nAll items disposed.",
  created_at: "2026-10-31T12:00:01Z"
}]]' > "$WORK/fixtures/comments-1.json"

WANT_OK_1="plan-health: OK - 1 open Epic(s) checked; none is wrap-up eligible without a fresh closeout record."
run_sensor -R fixture/repo
assert_case "AC1-02a fresh closeout (> max closed_at): exits 0" test "$RC" -eq 0
assert_case "AC1-02a fresh closeout (> max closed_at): stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-02a fresh closeout (> max closed_at): exact OK line" test "$OUT" = "$WANT_OK_1"

jq -n '[[{
  id: 301,
  body: "## Epic closeout: Exact timestamp boundary",
  created_at: "2026-10-31T12:00:00Z"
}]]' > "$WORK/fixtures/comments-1.json"
run_sensor -R fixture/repo
assert_case "AC1-02b fresh closeout (== max closed_at boundary): exits 0" test "$RC" -eq 0
assert_case "AC1-02b fresh closeout (== max closed_at boundary): stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-02b fresh closeout (== max closed_at boundary): exact OK line" test "$OUT" = "$WANT_OK_1"

# ---------------------------------------------------------------------------
# AC1-03: stale closeout (created_at between two child closures)
# ---------------------------------------------------------------------------
jq -n '[[
  {id: 201, number: 2, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"},
  {id: 202, number: 3, state: "closed", state_reason: "completed", closed_at: "2026-11-02T15:30:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}
]]' > "$WORK/fixtures/sub-1.json"
jq -n '[[{
  id: 301,
  body: "## Epic closeout: Wave 1 complete",
  created_at: "2026-11-01T09:00:00Z"
}]]' > "$WORK/fixtures/comments-1.json"

WANT_AC03="Epic #1 (open; 2/2 sub-issues closed; closeout: stale)
  stale closeout - newest record 2026-11-01T09:00:00Z predates the latest sub-issue closure 2026-11-02T15:30:00Z
  disposition required - Success criteria: Item A
plan-health: FLAGGED - 1 of 1 open Epic(s) wrap-up eligible without a fresh closeout record.
Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues."
run_sensor -R fixture/repo
assert_case "AC1-03 stale closeout: exits 1" test "$RC" -eq 1
assert_case "AC1-03 stale closeout: stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-03 stale closeout: exact stale output" test "$OUT" = "$WANT_AC03"

# ---------------------------------------------------------------------------
# AC1-04: marker not on line 1 or missing trailing space -> closeout: missing
# ---------------------------------------------------------------------------
setup_case
jq -n '[[{
  id: 104,
  number: 4,
  state: "open",
  comments: 1,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[{
  id: 204,
  number: 5,
  state: "closed",
  state_reason: "completed",
  closed_at: "2026-10-31T10:00:00Z",
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-4.json"

WANT_AC04="Epic #4 (open; 1/1 sub-issues closed; closeout: missing)
plan-health: FLAGGED - 1 of 1 open Epic(s) wrap-up eligible without a fresh closeout record.
Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues."

for vname in leading-blank greeting-line later-in-body no-trailing-space; do
  jq -n --arg v "$vname" '[[{
    id: 304,
    body: (
      if $v == "leading-blank" then "\n## Epic closeout: after blank"
      elif $v == "greeting-line" then "Hello team!\n## Epic closeout: after greeting"
      elif $v == "later-in-body" then "Paragraph 1.\n\n## Epic closeout: mid-comment"
      else "## Epic closeout:\nBody without space after colon"
      end
    ),
    created_at: "2026-11-05T00:00:00Z"
  }]]' > "$WORK/fixtures/comments-4.json"
  run_sensor -R fixture/repo
  assert_case "AC1-04 ($vname): exits 1" test "$RC" -eq 1
  assert_case "AC1-04 ($vname): stderr is empty" test ! -s "$WORK/err"
  assert_case "AC1-04 ($vname): flagged as closeout missing" test "$OUT" = "$WANT_AC04"
done

# ---------------------------------------------------------------------------
# AC1-05: 0 open Epics; 0 children and mixed open/closed children (no comments read)
# ---------------------------------------------------------------------------
setup_case
run_sensor -R fixture/repo
assert_case "AC1-05a zero open Epics: exits 0" test "$RC" -eq 0
assert_case "AC1-05a zero open Epics: stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-05a zero open Epics: exact OK line" test "$OUT" = "plan-health: OK - 0 open Epic(s) checked; none is wrap-up eligible without a fresh closeout record."

setup_case
jq -n '[[
  {
    id: 105,
    number: 1,
    state: "open",
    comments: 5,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: {total: 0},
    body: "### Success criteria\n- [ ] Draft item\n"
  },
  {
    id: 106,
    number: 2,
    state: "open",
    comments: 3,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: {total: 2},
    body: "### Success criteria\n- [ ] In-progress item\n"
  }
]]' > "$WORK/fixtures/epics.json"
printf '[[]]\n' > "$WORK/fixtures/sub-1.json"
jq -n '[[
  {id: 210, number: 10, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"},
  {id: 211, number: 11, state: "open", state_reason: null, closed_at: null, repository_url: "https://api.github.com/repos/fixture/repo"}
]]' > "$WORK/fixtures/sub-2.json"
# Deliberately omit comments-1.json and comments-2.json to prove comments are not read.
run_sensor -R fixture/repo
assert_case "AC1-05b zero-child and mixed-child Epics: exits 0" test "$RC" -eq 0
assert_case "AC1-05b zero-child and mixed-child Epics: stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-05b zero-child and mixed-child Epics: exact OK line" test "$OUT" = "plan-health: OK - 2 open Epic(s) checked; none is wrap-up eligible without a fresh closeout record."
assert_case "AC1-05b zero-child and mixed-child Epics: zero comments reads" not_grep_q "/comments" "$WORK/fixtures/case-calls.log"

# ---------------------------------------------------------------------------
# AC1-06: non-completed state_reason surfaced in API order; cross-repo child
# sharing an issue number stays distinct; never prints "closed #"
# ---------------------------------------------------------------------------
setup_case
jq -n '[[{
  id: 110,
  number: 10,
  state: "open",
  comments: 0,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 4},
  body: null
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[
  {id: 220, number: 5, state: "closed", state_reason: "completed", closed_at: "2026-10-31T08:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"},
  {id: 221, number: 7, state: "closed", state_reason: "not_planned", closed_at: "2026-10-31T09:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"},
  {id: 222, number: 7, state: "closed", state_reason: "not_planned", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/other-org/sibling-repo"},
  {id: 223, number: 8, state: "closed", state_reason: null, closed_at: "2026-10-31T11:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}
]]' > "$WORK/fixtures/sub-10.json"
printf '[[]]\n' > "$WORK/fixtures/comments-10.json"

WANT_AC06="Epic #10 (open; 4/4 sub-issues closed; closeout: missing)
  review - sub-issue #7 state_reason: not_planned
  review - sub-issue other-org/sibling-repo#7 state_reason: not_planned
  review - sub-issue #8 state_reason: none
plan-health: FLAGGED - 1 of 1 open Epic(s) wrap-up eligible without a fresh closeout record.
Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues."
run_sensor -R fixture/repo
assert_case "AC1-06 not_planned and cross-repo children: exits 1" test "$RC" -eq 1
assert_case "AC1-06 not_planned and cross-repo children: stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-06 not_planned and cross-repo children: exact review lines" test "$OUT" = "$WANT_AC06"
assert_case "AC1-06 stdout never contains 'closed #'" not_grep_qi "closed #" "$WORK/out"

# ---------------------------------------------------------------------------
# AC1-07: both ## and ### headings, section termination, checked/other/4-hash
# ignored, and CRLF bodies parsed identically without CR in stdout
# ---------------------------------------------------------------------------
setup_case
BODY_LF="$(printf '%s\n' \
  '# Overview' \
  '- [ ] Outside section' \
  '## Success criteria (phase 1)' \
  '- [x] Already checked' \
  '- [ ] Two-hash criterion   ' \
  '#### Success criteria nested four-hash' \
  '- [ ] Ignored under four hashes' \
  '### Deferred from onboarding' \
  '  - [ ] Three-hash deferred item' \
  '## Notes' \
  '- [ ] Ignored under Notes' \
  '### Success criteria (phase 2)' \
  '- [ ] Three-hash criterion' \
  '## Deferred from onboarding (extra)' \
  '- [ ] Two-hash deferred item')"
jq -n --arg body "$BODY_LF" '[[{
  id: 107,
  number: 7,
  state: "open",
  comments: 0,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: $body
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[{
  id: 207,
  number: 8,
  state: "closed",
  state_reason: "completed",
  closed_at: "2026-10-31T10:00:00Z",
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-7.json"
printf '[[]]\n' > "$WORK/fixtures/comments-7.json"

WANT_AC07="Epic #7 (open; 1/1 sub-issues closed; closeout: missing)
  disposition required - Success criteria: Two-hash criterion
  disposition required - Deferred from onboarding: Three-hash deferred item
  disposition required - Success criteria: Three-hash criterion
  disposition required - Deferred from onboarding: Two-hash deferred item
plan-health: FLAGGED - 1 of 1 open Epic(s) wrap-up eligible without a fresh closeout record.
Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues."
run_sensor -R fixture/repo
assert_case "AC1-07a heading levels and boundaries (LF): exits 1" test "$RC" -eq 1
assert_case "AC1-07a heading levels and boundaries (LF): stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-07a heading levels and boundaries (LF): exact output" test "$OUT" = "$WANT_AC07"

jq -n --arg body "$BODY_LF" '[[{
  id: 107,
  number: 7,
  state: "open",
  comments: 0,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: (($body | gsub("\n"; "\r\n")) + "\r\n")
}]]' > "$WORK/fixtures/epics.json"
run_sensor -R fixture/repo
assert_case "AC1-07b CRLF body: exits 1" test "$RC" -eq 1
assert_case "AC1-07b CRLF body: stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-07b CRLF body: matches LF output" test "$OUT" = "$WANT_AC07"
assert_case "AC1-07b CRLF body: no CR reaches stdout" test "$(tr -cd '\r' < "$WORK/out" | wc -c | tr -d ' ')" -eq 0

# ---------------------------------------------------------------------------
# AC1-08: closeout record on comment page 2 (101 comments)
# ---------------------------------------------------------------------------
setup_case
jq -n '[[{
  id: 108,
  number: 8,
  state: "open",
  comments: 101,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: "### Success criteria\n- [ ] Item\n"
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[{
  id: 208,
  number: 9,
  state: "closed",
  state_reason: "completed",
  closed_at: "2026-10-31T10:00:00Z",
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-8.json"
jq -n '[
  [range(1; 101) | {id: (400 + .), body: ("Progress note " + tostring), created_at: "2026-10-30T00:00:00Z"}],
  [{id: 501, body: "## Epic closeout: Page 2 closeout record", created_at: "2026-11-01T00:00:00Z"}]
]' > "$WORK/fixtures/comments-8.json"

run_sensor -R fixture/repo
assert_case "AC1-08 page-2 closeout (101 comments): exits 0" test "$RC" -eq 0
assert_case "AC1-08 page-2 closeout (101 comments): stderr is empty" test ! -s "$WORK/err"
assert_case "AC1-08 page-2 closeout (101 comments): exact OK line" test "$OUT" = "$WANT_OK_1"

# ---------------------------------------------------------------------------
# AC1-09: fail-closed UNCHECKABLE cases -> exit 3, zero stdout, stderr diagnostic
# ---------------------------------------------------------------------------
setup_valid_single_epic() {
  setup_case
  jq -n '[[{
    id: 109,
    number: 1,
    state: "open",
    comments: 1,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: {total: 1},
    body: "### Success criteria\n- [ ] Item\n"
  }]]' > "$WORK/fixtures/epics.json"
  jq -n '[[{
    id: 209,
    number: 2,
    state: "closed",
    state_reason: "completed",
    closed_at: "2026-10-31T10:00:00Z",
    repository_url: "https://api.github.com/repos/fixture/repo"
  }]]' > "$WORK/fixtures/sub-1.json"
  jq -n '[[{
    id: 309,
    body: "note",
    created_at: "2026-10-31T11:00:00Z"
  }]]' > "$WORK/fixtures/comments-1.json"
}

# 09a: sub-issue count != sub_issues_summary.total
setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 1,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 2},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 sub-issue count mismatch" "sub-issue|total|count"

# 09b: present total not a non-negative integer
for bad_total in '-1' '"1"' 'null' '1.5'; do
  setup_valid_single_epic
  jq -n --argjson t "$bad_total" '[[{
    id: 109,
    number: 1,
    state: "open",
    comments: 1,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: {total: $t},
    body: ""
  }]]' > "$WORK/fixtures/epics.json"
  assert_uncheckable "AC1-09 invalid sub_issues_summary.total ($bad_total)" "sub_issues_summary|total|Epic"
done

# 09c: sub_issues_summary not an object
for bad_summary in '[]' '"invalid"' '42' 'false'; do
  setup_valid_single_epic
  jq -n --argjson s "$bad_summary" '[[{
    id: 109,
    number: 1,
    state: "open",
    comments: 1,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: $s,
    body: ""
  }]]' > "$WORK/fixtures/epics.json"
  assert_uncheckable "AC1-09 non-object sub_issues_summary ($bad_summary)" "sub_issues_summary|Epic"
done

# 09d: state_reason not a lowercase identifier token (must NOT echo value)
setup_valid_single_epic
jq -n '[[{
  id: 209,
  number: 2,
  state: "closed",
  state_reason: "BAD_UPPER_TOKEN_XYZ",
  closed_at: "2026-10-31T10:00:00Z",
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-1.json"
assert_uncheckable "AC1-09 invalid state_reason token" "state_reason|sub-issue"
assert_case "AC1-09 invalid state_reason does not echo unvalidated value" not_grep_q "BAD_UPPER_TOKEN_XYZ" "$WORK/err"

# 09e: comment count != Epic comments
setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 2,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 comment count mismatch" "comment|count"

# 09f: repeated item id with expected count unchanged (sub-issues and comments)
setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 1,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 2},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[
  {id: 209, number: 2, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"},
  {id: 209, number: 3, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:05:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}
]]' > "$WORK/fixtures/sub-1.json"
assert_uncheckable "AC1-09 duplicate sub-issue id" "id|duplicate|sub-issue"

setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 2,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
jq -n '[[
  {id: 309, body: "first", created_at: "2026-10-31T11:00:00Z"},
  {id: 309, body: "## Epic closeout: second", created_at: "2026-10-31T12:00:00Z"}
]]' > "$WORK/fixtures/comments-1.json"
assert_uncheckable "AC1-09 duplicate comment id" "id|duplicate|comment"

# 09g: short non-final page (sub-issues and comments)
setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 1,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 100},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
jq -n '[
  [range(1; 100) | {id: (600 + .), number: ., state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}],
  [{id: 700, number: 100, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}]
]' > "$WORK/fixtures/sub-1.json"
assert_uncheckable "AC1-09 short non-final page (sub-issues)" "page|sub-issue"

setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 100,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 1},
  body: ""
}]]' > "$WORK/fixtures/epics.json"
jq -n '[
  [range(1; 100) | {id: (800 + .), body: "n", created_at: "2026-10-31T11:00:00Z"}],
  [{id: 900, body: "## Epic closeout: ok", created_at: "2026-10-31T12:00:00Z"}]
]' > "$WORK/fixtures/comments-1.json"
assert_uncheckable "AC1-09 short non-final page (comments)" "page|comment"

# 09h: gh failure on each of the three endpoints
setup_valid_single_epic
touch "$WORK/fixtures/epics.json.fail"
assert_uncheckable "AC1-09 gh failure on candidate issues endpoint" "epic|issues|read"

setup_valid_single_epic
touch "$WORK/fixtures/sub-1.json.fail"
assert_uncheckable "AC1-09 gh failure on sub-issues endpoint" "sub-issue|read"

setup_valid_single_epic
touch "$WORK/fixtures/comments-1.json.fail"
assert_uncheckable "AC1-09 gh failure on comments endpoint" "comment|read"

# 09i: non-JSON output and multi-document JSON
setup_valid_single_epic
printf 'not-json-at-all\n' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 non-JSON output" "JSON|malformed|epic"

setup_valid_single_epic
printf '[[]]\n[[]]\n' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 multiple JSON documents" "JSON|document|epic"

# 09j: document not an array of pages
for bad_doc in '{}' '[]' '[{}]' 'null'; do
  setup_valid_single_epic
  printf '%s\n' "$bad_doc" > "$WORK/fixtures/epics.json"
  assert_uncheckable "AC1-09 invalid page container ($bad_doc)" "page|malformed|epic"
done

# 09k: closed sub-issue without closed_at
setup_valid_single_epic
jq -n '[[{
  id: 209,
  number: 2,
  state: "closed",
  state_reason: "completed",
  closed_at: null,
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-1.json"
assert_uncheckable "AC1-09 closed sub-issue with null closed_at" "closed_at|timestamp|sub-issue"

# 09l: impossible timestamp 2026-02-31T00:00:00Z in closed_at and in created_at
setup_valid_single_epic
jq -n '[[{
  id: 209,
  number: 2,
  state: "closed",
  state_reason: "completed",
  closed_at: "2026-02-31T00:00:00Z",
  repository_url: "https://api.github.com/repos/fixture/repo"
}]]' > "$WORK/fixtures/sub-1.json"
assert_uncheckable "AC1-09 impossible closed_at (2026-02-31T00:00:00Z)" "closed_at|timestamp|sub-issue"

setup_valid_single_epic
jq -n '[[{
  id: 309,
  body: "## Epic closeout: bad date",
  created_at: "2026-02-31T00:00:00Z"
}]]' > "$WORK/fixtures/comments-1.json"
assert_uncheckable "AC1-09 impossible created_at (2026-02-31T00:00:00Z)" "created_at|timestamp|comment"

# 09m: late failure after an earlier Epic was already found flagged -> no partial stdout
setup_case
jq -n '[[
  {
    id: 111,
    number: 1,
    state: "open",
    comments: 0,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: {total: 1},
    body: "### Success criteria\n- [ ] Earlier Epic item\n"
  },
  {
    id: 112,
    number: 2,
    state: "open",
    comments: 1,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: {total: 1},
    body: "### Success criteria\n- [ ] Later Epic item\n"
  }
]]' > "$WORK/fixtures/epics.json"
jq -n '[[{id: 211, number: 3, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}]]' > "$WORK/fixtures/sub-1.json"
printf '[[]]\n' > "$WORK/fixtures/comments-1.json"
jq -n '[[{id: 212, number: 4, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}]]' > "$WORK/fixtures/sub-2.json"
touch "$WORK/fixtures/comments-2.json.fail"
assert_uncheckable "AC1-09 late failure after flagged Epic #1" "Epic #2|comment|read"

# 09n: decimal-spelled integer count mismatches (2.0), raw NUL byte, invalid JSON 01, and missing Epic body
setup_valid_single_epic
cat > "$WORK/fixtures/epics.json" <<'JSON'
[[{"id":109,"number":1,"state":"open","comments":0,"repository_url":"https://api.github.com/repos/fixture/repo","sub_issues_summary":{"total":2.0},"body":""}]]
JSON
printf '[[]]\n' > "$WORK/fixtures/sub-1.json"
assert_uncheckable "AC1-09 decimal-spelled total 2.0 mismatch" "sub-issue|total|count"

setup_valid_single_epic
cat > "$WORK/fixtures/epics.json" <<'JSON'
[[{"id":109,"number":1,"state":"open","comments":2.0,"repository_url":"https://api.github.com/repos/fixture/repo","sub_issues_summary":{"total":1},"body":""}]]
JSON
printf '[[]]\n' > "$WORK/fixtures/comments-1.json"
assert_uncheckable "AC1-09 decimal-spelled comments 2.0 mismatch" "comment|count"

setup_valid_single_epic
printf '[[]]\000' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 raw NUL byte in response" "NUL|malformed|empty"

setup_valid_single_epic
printf '[[{"id":01}]]\n' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 invalid leading-zero JSON number 01" "JSON|syntax|malformed"

for bad_tok in 'NaN1' 'sNaN' 'Infinity'; do
  setup_valid_single_epic
  printf '[[{"id":109,"number":1,"state":"open","comments":0,"repository_url":"https://api.github.com/repos/fixture/repo","sub_issues_summary":{"total":0},"body":%s}]]\n' "$bad_tok" > "$WORK/fixtures/epics.json"
  assert_uncheckable "AC1-09 invalid non-RFC-8259 token ($bad_tok)" "JSON|token|syntax|malformed"
done

setup_valid_single_epic
jq -n '[[{
  id: 109,
  number: 1,
  state: "open",
  comments: 0,
  repository_url: "https://api.github.com/repos/fixture/repo",
  sub_issues_summary: {total: 0}
}]]' > "$WORK/fixtures/epics.json"
assert_uncheckable "AC1-09 Epic item missing body key" "body|Epic|metadata"

# ---------------------------------------------------------------------------
# AC1-10: bad CLI arguments -> exit 2, empty stdout, 0 gh calls; -h/--help -> 0
# ---------------------------------------------------------------------------
check_bad_args() {
  local label="$1"
  shift
  setup_case
  run_sensor "$@"
  assert_case "AC1-10 $label: exits 2" test "$RC" -eq 2
  assert_case "AC1-10 $label: stdout is empty" test ! -s "$WORK/out"
  assert_case "AC1-10 $label: stderr is non-empty" test -s "$WORK/err"
  assert_case "AC1-10 $label: zero gh calls" test "$CASE_CALLS" -eq 0
}

check_bad_args "unknown option" --bogus
check_bad_args "positional argument" fixture/repo
check_bad_args "-R without value" -R
check_bad_args "--repo without value" --repo
check_bad_args "malformed repo (no slash)" -R justowner
check_bad_args "malformed repo (leading hyphen owner)" -R -bad/repo
check_bad_args "malformed repo (dot repo)" -R owner/.
check_bad_args "malformed repo (dotdot repo)" -R owner/..
check_bad_args "malformed repo (extra slash)" -R owner/repo/extra
check_bad_args "repeated -R" -R fixture/repo -R other/repo
check_bad_args "repeated -R/--repo" -R fixture/repo --repo fixture/repo

setup_case
run_sensor --no-gh-path -R fixture/repo
assert_case "AC1-10 missing gh dependency: exits 2" test "$RC" -eq 2
assert_case "AC1-10 missing gh dependency: stdout is empty" test ! -s "$WORK/out"
assert_case "AC1-10 missing gh dependency: stderr is non-empty" test -s "$WORK/err"

for hflag in -h --help; do
  setup_case
  run_sensor "$hflag"
  assert_case "AC1-10 $hflag: exits 0" test "$RC" -eq 0
  assert_case "AC1-10 $hflag: stderr is empty" test ! -s "$WORK/err"
  assert_case "AC1-10 $hflag: zero gh calls" test "$CASE_CALLS" -eq 0
  assert_case "AC1-10 $hflag: documents GET-only, marker, neutralization, and exit codes" \
    help_has_required_terms "$WORK/out"
done

# ---------------------------------------------------------------------------
# Supporting cases: default repo placeholders, --repo, PR exclusion, ascending
# Epic order, absent sub_issues_summary, and [no-auto-close] link hygiene
# ---------------------------------------------------------------------------
setup_case
run_sensor --expect-default-repo
assert_case "Supporting default repo placeholders: exits 0" test "$RC" -eq 0
assert_case "Supporting default repo placeholders: stderr is empty" test ! -s "$WORK/err"
assert_stdout_exact "Supporting default repo placeholders: exact OK line" "plan-health: OK - 0 open Epic(s) checked; none is wrap-up eligible without a fresh closeout record."

setup_case
run_sensor --repo fixture/repo
assert_case "Supporting --repo flag: exits 0" test "$RC" -eq 0
assert_case "Supporting --repo flag: stderr is empty" test ! -s "$WORK/err"
assert_stdout_exact "Supporting --repo flag: exact OK line" "plan-health: OK - 0 open Epic(s) checked; none is wrap-up eligible without a fresh closeout record."

# PR exclusion, absent sub_issues_summary, ascending Epic order, NBSP heading, C1 control, and neutralization
setup_case
CTRL_BELL="$(printf '\007')"
jq -n --arg bell "$CTRL_BELL" '[[
  {
    id: 901,
    number: 9,
    state: "open",
    comments: 0,
    repository_url: "https://api.github.com/repos/fixture/repo",
    body: ("### Success criteria\n" +
      "- [ ] Fixes #4 and closes: org/repo#12\n" +
      "- [ ] Resolve https://github.com/org/repo/issues/99 and Fixes HTTPS://example.org/a/b/issues/42\n" +
      "- [ ] Keep prefix #4, unclosed #5, and auto_fixes #6 as written\n" +
      "- [ ] Strip bell" + $bell + "and\u0085nel\tkeep tab\n" +
      "##\u00a0Other NBSP heading\n" +
      "- [ ] Must not leak after NBSP heading\n")
  },
  {
    id: 902,
    number: 50,
    state: "open",
    comments: 0,
    pull_request: {url: "https://api.github.com/repos/fixture/repo/pulls/50"},
    repository_url: "https://api.github.com/repos/fixture/repo",
    body: "PR item excluded"
  },
  {
    id: 903,
    number: 2,
    state: "open",
    comments: 0,
    repository_url: "https://api.github.com/repos/fixture/repo",
    sub_issues_summary: null,
    body: "## Deferred from onboarding\n- [ ] Earlier number Epic #2\n"
  }
]]' > "$WORK/fixtures/epics.json"
jq -n '[[{id: 910, number: 11, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}]]' > "$WORK/fixtures/sub-9.json"
printf '[[]]\n' > "$WORK/fixtures/comments-9.json"
jq -n '[[{id: 911, number: 12, state: "closed", state_reason: "completed", closed_at: "2026-10-31T10:00:00Z", repository_url: "https://api.github.com/repos/fixture/repo"}]]' > "$WORK/fixtures/sub-2.json"
printf '[[]]\n' > "$WORK/fixtures/comments-2.json"

WANT_SUPPORT="$(printf '%s\n' \
  'Epic #2 (open; 1/1 sub-issues closed; closeout: missing)' \
  '  disposition required - Deferred from onboarding: Earlier number Epic #2' \
  'Epic #9 (open; 1/1 sub-issues closed; closeout: missing)' \
  '  disposition required - Success criteria: Fixes [no-auto-close] #4 and closes: [no-auto-close] org/repo#12' \
  '  disposition required - Success criteria: Resolve [no-auto-close] https://github.com/org/repo/issues/99 and Fixes [no-auto-close] HTTPS://example.org/a/b/issues/42' \
  '  disposition required - Success criteria: Keep prefix #4, unclosed #5, and auto_fixes #6 as written' \
  $'  disposition required - Success criteria: Strip bellandnel\tkeep tab' \
  'plan-health: FLAGGED - 2 of 2 open Epic(s) wrap-up eligible without a fresh closeout record.' \
  'Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues.')"
run_sensor -R fixture/repo
assert_case "Supporting PR exclusion, ascending order, absent summary, neutralization: exits 1" test "$RC" -eq 1
assert_case "Supporting PR exclusion, ascending order, absent summary, neutralization: stderr is empty" test ! -s "$WORK/err"
assert_case "Supporting PR exclusion, ascending order, absent summary, neutralization: exact output" test "$OUT" = "$WANT_SUPPORT"

# ---------------------------------------------------------------------------
# AC1-11: cumulative call-log GET-only proof & global link-hygiene check
# ---------------------------------------------------------------------------
assert_case "AC1-11 cumulative call log is non-empty" test -s "$WORK/all-calls.log"
assert_case "AC1-11 every gh call matches api repos/... --paginate --slurp --method GET" \
  not_grep_ev "^api repos/[^ ]+ --paginate --slurp --method GET$" "$WORK/all-calls.log"
assert_case "AC1-11 unexpected log does not exist" test ! -e "$WORK/unexpected.log"
for forbidden in POST PATCH PUT DELETE -X -f -F --input --field --raw-field; do
  assert_case "AC1-11 call log excludes $forbidden" \
    not_grep_eq "(^|[[:space:]])${forbidden}([[:space:]]|=|$)" "$WORK/all-calls.log"
done

AUTOCLOSE_RE='(^|[^A-Za-z0-9_])(close[sd]?|fix(e[sd])?|resolve[sd]?):?[[:space:]]+(([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]|https?://)'
assert_case "Link hygiene across all stdout and stderr lines" \
  not_grep_ie "$AUTOCLOSE_RE" "$WORK/all-output.log"

t_summary
