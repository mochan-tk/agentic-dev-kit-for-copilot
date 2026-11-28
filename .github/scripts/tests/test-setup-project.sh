#!/usr/bin/env bash
# test-setup-project.sh — regression tests for .github/scripts/setup-project.sh.
#
# Scope here: the working views `init` ensures and the item paths shared by
# `add` / `dates`. The script talks to GitHub through `gh project …`,
# `gh issue …`, and `gh api graphql`; the shim below answers all three, so no
# network, auth, or Projects permissions are needed.
#
# Why views are worth a guard: `createProjectV2View` accepts only a name and
# a layout, and the board is created once per adopting repository, so a
# silent regression here is invisible until an adopter opens the board.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
# shellcheck source=/dev/null
. "$HERE/lib.sh"

SCRIPT="$REPO_ROOT/.github/scripts/setup-project.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/projtest.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# A `gh` stand-in for the project surface. Existing views come from
# $VIEWS_FIXTURE (one name per line); every createProjectV2View call appends
# its arguments to $CREATED_LOG. CREATE_FAILS=1 makes creation refuse, which
# models an account without Projects write access.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'SHIM'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  project)
    case "${2:-}" in
      list)  printf '{"projects":[{"number":6,"title":"r roadmap","closed":false}]}\n' ;;
      view)
        case "$*" in
          *".url"*) printf 'https://github.com/orgs/o/projects/6\n' ;;
          *)        printf 'PVT_test\n' ;;
        esac
        ;;
      field-list)
        if [ -n "${FIELD_LIST_JSON:-}" ]; then
          printf '%s\n' "$FIELD_LIST_JSON"
        else
          printf '%s\n' '{"fields":[{"id":"F_START","name":"Start date"},{"id":"F_TARGET","name":"Target date"},{"id":"F_KIND","name":"Kind","options":[{"id":"O_EPIC","name":"Epic"},{"id":"O_TASK","name":"Task"}]}]}'
        fi
        ;;
      field-create)
        [ -n "${FIELD_CREATE_LOG:-}" ] && printf '%s\n' "$*" >> "$FIELD_CREATE_LOG"
        ;;
      item-list)
        [ -n "${ITEM_LIST_LOG:-}" ] && printf '%s\n' "$*" >> "$ITEM_LIST_LOG"
        if [ -n "${ITEM_LIST_FIXTURE:-}" ]; then
          cat "$ITEM_LIST_FIXTURE"
        else
          printf '{"items":[],"totalCount":0}\n'
        fi
        ;;
      item-add)
        [ -n "${ITEM_ADD_LOG:-}" ] && printf '%s\n' "$*" >> "$ITEM_ADD_LOG"
        # The real command carries `--jq .id`, so emit the projected value,
        # not the pre-jq JSON object.
        printf 'PVTI_existing\n'
        ;;
      item-edit)
        [ -n "${ITEM_EDIT_LOG:-}" ] && printf '%s\n' "$*" >> "$ITEM_EDIT_LOG"
        ;;
      link)  : ;;
      *)     : ;;
    esac
    ;;
  api)
    # `$*` still holds the leading `api`, so match on the path that follows.
    args="$*"
    case "$args" in
      "api user"*)
        # The auth preflight probes `gh api user`. AUTHED=0 models an
        # unauthenticated gh, which the real CLI reports as a failed call.
        [ "${AUTHED:-1}" = "1" ] || exit 1
        printf 'octocat\n'
        ;;
      *createProjectV2View*)
        [ "${CREATE_FAILS:-0}" = "1" ] && exit 1
        printf '%s\n' "$args" >> "$CREATED_LOG"
        printf '{"data":{"createProjectV2View":{"projectV2View":{"id":"PVTV_x"}}}}\n'
        ;;
      *views*)
        # --jq '.data.node.views.nodes[].name' is applied by real gh; the
        # shim emits the already-projected list the script consumes.
        cat "$VIEWS_FIXTURE"
        ;;
      *) : ;;
    esac
    ;;
  repo) printf 'o/r\n' ;;
  issue)
    printf '{"url":"https://github.com/o/r/issues/%s","labels":%s}\n' \
      "${3:-42}" "${ISSUE_LABELS_JSON:-[]}"
    ;;
  *) : ;;
esac
SHIM
chmod +x "$WORK/bin/gh"
PATH="$WORK/bin:$PATH"
export PATH

run_init() {
  VIEWS_FIXTURE="$1" CREATED_LOG="$2" CREATE_FAILS="${3:-0}" AUTHED="${AUTHED:-1}" \
    bash "$SCRIPT" init --owner o -R o/r 2>&1
}

run_add() {
  ITEM_ADD_LOG="$1" ITEM_EDIT_LOG="$2" ISSUE_LABELS_JSON="$3" \
    bash "$SCRIPT" add --owner o --project 6 --issue 42 -R o/r 2>&1
}

run_dates() {
  ITEM_ADD_LOG="$1" ITEM_EDIT_LOG="$2" ISSUE_LABELS_JSON="$3" \
    bash "$SCRIPT" dates --owner o --project 6 --issue 42 \
      --start 2026-08-01 --target 2026-08-05 -R o/r 2>&1
}

run_undated() {
  ITEM_LIST_FIXTURE="$1" ITEM_LIST_LOG="$2" \
    ITEM_ADD_LOG="$3" ITEM_EDIT_LOG="$4" FIELD_CREATE_LOG="$5" \
    bash "$SCRIPT" undated --owner o --project 6 -R o/r 2>&1
}

# --- an empty board gains all three views ---------------------------------
: > "$WORK/views-none.txt"
: > "$WORK/created-none.log"
out=$(run_init "$WORK/views-none.txt" "$WORK/created-none.log")
missing=""
for v in Roadmap Kanban Backlog; do
  grep -q "$v" "$WORK/created-none.log" || missing="$missing $v"
done
if [ -z "$missing" ]; then
  t_ok "init creates Roadmap, Kanban and Backlog on a bare board"
else
  t_fail "init creates Roadmap, Kanban and Backlog on a bare board (missing:$missing)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

# Each view must ask for its own layout, or the board looks right and reads wrong.
layouts_ok=1
grep -q 'Roadmap.*ROADMAP_LAYOUT\|ROADMAP_LAYOUT.*Roadmap' "$WORK/created-none.log" || layouts_ok=0
grep -q 'Kanban.*BOARD_LAYOUT\|BOARD_LAYOUT.*Kanban' "$WORK/created-none.log" || layouts_ok=0
grep -q 'Backlog.*TABLE_LAYOUT\|TABLE_LAYOUT.*Backlog' "$WORK/created-none.log" || layouts_ok=0
if [ "$layouts_ok" = "1" ]; then
  t_ok "each view is created with its own layout"
else
  t_fail "each view is created with its own layout"
  sed 's/^/    # /' "$WORK/created-none.log"
fi

# --- re-running creates nothing -------------------------------------------
printf 'Roadmap\nKanban\nBacklog\n' > "$WORK/views-all.txt"
: > "$WORK/created-all.log"
run_init "$WORK/views-all.txt" "$WORK/created-all.log" >/dev/null
if [ ! -s "$WORK/created-all.log" ]; then
  t_ok "re-running an already-viewed board creates nothing"
else
  t_fail "re-running an already-viewed board creates nothing"
  sed 's/^/    # /' "$WORK/created-all.log"
fi

# --- a partially built board gains only what is missing -------------------
# An adopter who made a Kanban view by hand keeps it; the other two appear.
printf 'Kanban\n' > "$WORK/views-partial.txt"
: > "$WORK/created-partial.log"
run_init "$WORK/views-partial.txt" "$WORK/created-partial.log" >/dev/null
if grep -q 'Roadmap' "$WORK/created-partial.log" \
   && grep -q 'Backlog' "$WORK/created-partial.log" \
   && ! grep -q '"Kanban"' "$WORK/created-partial.log"; then
  t_ok "a partially built board gains only the missing views"
else
  t_fail "a partially built board gains only the missing views"
  sed 's/^/    # /' "$WORK/created-partial.log"
fi

# --- refused creation warns but does not abort setup ----------------------
# Projects write access varies by account; losing the views must not cost
# the adopter the board and its fields.
: > "$WORK/views-fail.txt"
: > "$WORK/created-fail.log"
out=$(run_init "$WORK/views-fail.txt" "$WORK/created-fail.log" 1)
rc=$?
if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q 'warning: could not create'; then
  t_ok "a refused view creation warns and setup still completes"
else
  t_fail "a refused view creation warns and setup still completes (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

# --- unauthenticated gh stops the run at the preflight ---------------------
# Without this guard the script proceeds and fails later inside a project API
# call, where the error names the call rather than the cause. The three
# sibling setup scripts have had this probe all along.
: > "$WORK/views-auth.txt"
: > "$WORK/created-auth.log"
out=$(AUTHED=0 run_init "$WORK/views-auth.txt" "$WORK/created-auth.log")
rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q 'gh is not authenticated'; then
  t_ok "unauthenticated gh fails at the preflight"
else
  t_fail "unauthenticated gh fails at the preflight (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi
if printf '%s\n' "$out" | grep -q 'gh auth login'; then
  t_ok "the preflight names the fix"
else
  t_fail "the preflight names the fix"
fi
# Stopping *before* any project call is the point: a guard that fires after
# the board is half-built is not a preflight.
if [ ! -s "$WORK/created-auth.log" ] \
   && ! printf '%s\n' "$out" | grep -q 'Reusing project\|Created DATE field'; then
  t_ok "the preflight stops before touching the project"
else
  t_fail "the preflight stops before touching the project"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

# --- add places an undated Epic and sets Kind ------------------------------
: > "$WORK/item-add-epic.log"
: > "$WORK/item-edit-epic.log"
out=$(run_add "$WORK/item-add-epic.log" "$WORK/item-edit-epic.log" \
  '[{"name":"type:epic"}]')
rc=$?
if [ "$rc" -eq 0 ] \
   && grep -q 'item-add.*--url https://github.com/o/r/issues/42' \
      "$WORK/item-add-epic.log" \
   && grep -q -- '--single-select-option-id O_EPIC' \
      "$WORK/item-edit-epic.log"; then
  t_ok "add places an undated Epic and sets Kind"
else
  t_fail "add places an undated Epic and sets Kind (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi
if grep -q -- '--date' "$WORK/item-edit-epic.log"; then
  t_fail "add does not write dates"
else
  t_ok "add does not write dates"
fi

# --- add derives Task Kind through the same helper -------------------------
: > "$WORK/item-add-task.log"
: > "$WORK/item-edit-task.log"
run_add "$WORK/item-add-task.log" "$WORK/item-edit-task.log" \
  '[{"name":"type:task"}]' >/dev/null
if grep -q -- '--single-select-option-id O_TASK' "$WORK/item-edit-task.log"; then
  t_ok "add derives Task Kind from the issue label"
else
  t_fail "add derives Task Kind from the issue label"
fi

# --- re-adding reuses the item ID returned by GitHub -----------------------
: > "$WORK/item-add-twice.log"
: > "$WORK/item-edit-twice.log"
run_add "$WORK/item-add-twice.log" "$WORK/item-edit-twice.log" \
  '[{"name":"type:epic"}]' >/dev/null
run_add "$WORK/item-add-twice.log" "$WORK/item-edit-twice.log" \
  '[{"name":"type:epic"}]' >/dev/null
if [ "$(grep -c -- '--id PVTI_existing' "$WORK/item-edit-twice.log")" -eq 2 ]; then
  t_ok "re-adding reuses the existing project item ID"
else
  t_fail "re-adding reuses the existing project item ID"
fi

# --- dates still writes two dates and applies Kind -------------------------
: > "$WORK/item-add-dates.log"
: > "$WORK/item-edit-dates.log"
run_dates "$WORK/item-add-dates.log" "$WORK/item-edit-dates.log" \
  '[{"name":"type:task"}]' >/dev/null
date_edits=$(grep -c -- '--date 2026-08-' "$WORK/item-edit-dates.log")
if [ "$date_edits" -eq 2 ] \
   && grep -q -- '--single-select-option-id O_TASK' \
      "$WORK/item-edit-dates.log"; then
  t_ok "dates writes the real span and shares Kind handling"
else
  t_fail "dates writes the real span and shares Kind handling"
fi

# --- add emits neutral reminder and rejects date flags ---------------------
: > "$WORK/item-add-remind.log"
: > "$WORK/item-edit-remind.log"
out=$(run_add "$WORK/item-add-remind.log" "$WORK/item-edit-remind.log" \
  '[{"name":"type:epic"}]')
rc=$?
want_reminder="Note: add does not change schedule dates. If dates are missing, propose a span and, after owner approval, set it with 'setup-project.sh dates'."
if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -Fxq "$want_reminder"; then
  t_ok "add prints the neutral schedule-date reminder"
else
  t_fail "add prints the neutral schedule-date reminder (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

cat > "$WORK/items-already-dated.json" <<'JSON'
{
  "items": [
    {
      "id": "PVTI_existing",
      "kind": "Task",
      "repository": "https://github.com/o/r",
      "start date": "2026-08-01",
      "status": "Todo",
      "target date": "2026-08-05",
      "title": "Already scheduled task",
      "content": {
        "body": "",
        "number": 42,
        "repository": "o/r",
        "title": "Already scheduled task",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/42"
      }
    }
  ],
  "totalCount": 1
}
JSON
: > "$WORK/add-dated-list.log"
: > "$WORK/add-dated-add.log"
: > "$WORK/add-dated-edit.log"
out=$(ITEM_LIST_FIXTURE="$WORK/items-already-dated.json" \
  ITEM_LIST_LOG="$WORK/add-dated-list.log" \
  run_add "$WORK/add-dated-add.log" "$WORK/add-dated-edit.log" \
  '[{"name":"type:task"}]')
rc=$?
if [ "$rc" -eq 0 ] \
   && printf '%s\n' "$out" | grep -Fxq "$want_reminder" \
   && ! printf '%s\n' "$out" | grep -q 'has no Start or Target date' \
   && ! grep -q -- '--date' "$WORK/add-dated-edit.log" \
   && [ ! -s "$WORK/add-dated-list.log" ]; then
  t_ok "re-adding an already-dated item keeps dates, skips item-list and avoids false diagnosis"
else
  t_fail "re-adding an already-dated item keeps dates, skips item-list and avoids false diagnosis (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

expect_rc_grep 2 'unknown argument for add: --start' \
  "add keeps rejecting --start date flags" \
  bash "$SCRIPT" add --owner o --project 6 --issue 42 --start 2026-08-01 -R o/r

# --- undated lists target-repo issues missing Start or Target --------------
cat > "$WORK/items-mixed.json" <<'JSON'
{
  "items": [
    {
      "id": "PVTI_10",
      "kind": "Task",
      "labels": ["type:task"],
      "repository": "https://github.com/o/r",
      "status": "Todo",
      "target date": "2026-08-10",
      "title": "Wire task ten",
      "content": {
        "body": "",
        "number": 10,
        "repository": "o/r",
        "title": "Wire task ten",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/10"
      }
    },
    {
      "id": "PVTI_2",
      "labels": [],
      "repository": "https://github.com/O/R",
      "status": "Todo",
      "title": "Bootstrap epic two",
      "content": {
        "body": "",
        "number": 2,
        "repository": "O/R",
        "title": "Bootstrap epic two",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/2"
      }
    },
    {
      "id": "PVTI_5",
      "kind": "Epic",
      "labels": ["type:epic"],
      "repository": "https://github.com/o/r",
      "start date": "2026-08-01",
      "status": "In Progress",
      "title": "Phase five",
      "content": {
        "body": "",
        "number": 5,
        "repository": "o/r",
        "title": "Phase five",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/5"
      }
    },
    {
      "id": "PVTI_7",
      "kind": "Task",
      "labels": ["type:task"],
      "repository": "https://github.com/o/r",
      "start date": "2026-08-01",
      "status": "Done",
      "target date": "2026-08-05",
      "title": "Already scheduled",
      "content": {
        "body": "",
        "number": 7,
        "repository": "o/r",
        "title": "Already scheduled",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/7"
      }
    },
    {
      "id": "PVTI_pr8",
      "repository": "https://github.com/o/r",
      "status": "In Progress",
      "title": "Draft PR eight",
      "content": {
        "body": "",
        "number": 8,
        "repository": "o/r",
        "title": "Draft PR eight",
        "type": "PullRequest",
        "url": "https://github.com/o/r/pull/8"
      }
    },
    {
      "id": "PVTI_other",
      "kind": "Task",
      "repository": "https://github.com/other/repo",
      "status": "Todo",
      "title": "Foreign issue",
      "content": {
        "body": "",
        "number": 99,
        "repository": "other/repo",
        "title": "Foreign issue",
        "type": "Issue",
        "url": "https://github.com/other/repo/issues/99"
      }
    },
    {
      "id": "PVTI_draft",
      "status": "Todo",
      "title": "UI scratch draft",
      "content": {
        "body": "",
        "id": "DI_1",
        "title": "UI scratch draft",
        "type": "DraftIssue"
      }
    }
  ],
  "totalCount": 7
}
JSON
: > "$WORK/undated-list.log"
: > "$WORK/undated-add.log"
: > "$WORK/undated-edit.log"
: > "$WORK/undated-field.log"
out=$(run_undated "$WORK/items-mixed.json" "$WORK/undated-list.log" \
  "$WORK/undated-add.log" "$WORK/undated-edit.log" "$WORK/undated-field.log")
rc=$?
want_undated='#2  kind=-  start=-  target=-  Bootstrap epic two
#5  kind=Epic  start=2026-08-01  target=-  Phase five
#10  kind=Task  start=-  target=2026-08-10  Wire task ten
Note: 1 item(s) from other repositories skipped.
Note: 1 draft item(s) have no issue number and are not listed.
3 issue(s) on project #6 lack a Start or Target date.'
if [ "$rc" -eq 0 ] && [ "$out" = "$want_undated" ]; then
  t_ok "undated lists target-repo undated issues sorted by number with notes and summary"
else
  t_fail "undated lists target-repo undated issues sorted by number with notes and summary (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi
if grep -Eq -- '--limit [1-9][0-9]*' "$WORK/undated-list.log"; then
  t_ok "undated passes an explicit --limit to gh project item-list"
else
  t_fail "undated passes an explicit --limit to gh project item-list"
  sed 's/^/    # /' "$WORK/undated-list.log"
fi
if [ "$rc" -eq 0 ] \
   && [ ! -s "$WORK/undated-add.log" ] \
   && [ ! -s "$WORK/undated-edit.log" ] \
   && [ ! -s "$WORK/undated-field.log" ]; then
  t_ok "undated performs zero item-add, item-edit or field-create writes"
else
  t_fail "undated performs zero item-add, item-edit or field-create writes (rc=$rc)"
fi
if [ "$rc" -eq 0 ] && [ -n "$out" ] && ! printf '%s\n' "$out" | LC_ALL=C grep -q '[^ -~]'; then
  t_ok "undated output is pure ASCII"
else
  t_fail "undated output is pure ASCII (rc=$rc)"
fi

# --- undated preserves UTF-8 issue titles while keeping script text ASCII --
cat > "$WORK/items-utf8-title.json" <<'JSON'
{
  "items": [
    {
      "id": "PVTI_12",
      "kind": "Task",
      "labels": ["type:task"],
      "repository": "https://github.com/o/r",
      "status": "Todo",
      "title": "Caf\u00e9\tmenu\ncheck",
      "content": {
        "body": "",
        "number": 12,
        "repository": "o/r",
        "title": "Caf\u00e9\tmenu\ncheck",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/12"
      }
    },
    {
      "id": "PVTI_other_u",
      "kind": "Task",
      "repository": "https://github.com/other/repo",
      "status": "Todo",
      "title": "Other repo item",
      "content": {
        "body": "",
        "number": 99,
        "repository": "other/repo",
        "title": "Other repo item",
        "type": "Issue",
        "url": "https://github.com/other/repo/issues/99"
      }
    },
    {
      "id": "PVTI_draft_u",
      "status": "Todo",
      "title": "Draft scratch",
      "content": {
        "body": "",
        "id": "DI_2",
        "title": "Draft scratch",
        "type": "DraftIssue"
      }
    }
  ],
  "totalCount": 3
}
JSON
: > "$WORK/utf8-list.log"
: > "$WORK/utf8-add.log"
: > "$WORK/utf8-edit.log"
: > "$WORK/utf8-field.log"
out=$(run_undated "$WORK/items-utf8-title.json" "$WORK/utf8-list.log" \
  "$WORK/utf8-add.log" "$WORK/utf8-edit.log" "$WORK/utf8-field.log")
rc=$?
cafe_title=$(printf 'Caf\303\251 menu check')
want_utf8=$(printf '#12  kind=Task  start=-  target=-  %s\nNote: 1 item(s) from other repositories skipped.\nNote: 1 draft item(s) have no issue number and are not listed.\n1 issue(s) on project #6 lack a Start or Target date.' "$cafe_title")
framed_only=$(printf '%s\n' "$out" | LC_ALL=C sed "s/$cafe_title//g")
if [ "$rc" -eq 0 ] \
   && [ "$out" = "$want_utf8" ] \
   && printf '%s\n' "$out" | LC_ALL=C grep -q '[^ -~]' \
   && [ -n "$framed_only" ] \
   && ! printf '%s\n' "$framed_only" | LC_ALL=C grep -q '[^ -~]' \
   && [ ! -s "$WORK/utf8-add.log" ] \
   && [ ! -s "$WORK/utf8-edit.log" ] \
   && [ ! -s "$WORK/utf8-field.log" ]; then
  t_ok "undated preserves verbatim UTF-8 issue titles while keeping script-generated text ASCII"
else
  t_fail "undated preserves verbatim UTF-8 issue titles while keeping script-generated text ASCII (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

# --- undated exits 0 when zero issues are undated and resolves repo default
: > "$WORK/undated-empty-list.log"
: > "$WORK/undated-empty-add.log"
: > "$WORK/undated-empty-edit.log"
: > "$WORK/undated-empty-field.log"
out=$(ITEM_LIST_FIXTURE="$WORK/items-already-dated.json" \
  ITEM_LIST_LOG="$WORK/undated-empty-list.log" \
  ITEM_ADD_LOG="$WORK/undated-empty-add.log" \
  ITEM_EDIT_LOG="$WORK/undated-empty-edit.log" \
  FIELD_CREATE_LOG="$WORK/undated-empty-field.log" \
  bash "$SCRIPT" undated --project 6 2>&1)
rc=$?
if [ "$rc" -eq 0 ] \
   && [ "$out" = "0 issue(s) on project #6 lack a Start or Target date." ] \
   && [ ! -s "$WORK/undated-empty-add.log" ] \
   && [ ! -s "$WORK/undated-empty-edit.log" ]; then
  t_ok "undated exits 0 with zero count and no notes when all issues have dates"
else
  t_fail "undated exits 0 with zero count and no notes when all issues have dates (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

# --- undated fails with init pointer when either date field is missing -----
FIELD_NO_START='{"fields":[{"id":"F_TARGET","name":"Target date"}]}'
FIELD_NO_TARGET='{"fields":[{"id":"F_START","name":"Start date"}]}'
expect_rc_grep 1 \
  "error: project #6 has no 'Start date'/'Target date' fields - run 'setup-project.sh init' first" \
  "undated exits 1 pointing to init when Start date field is missing" \
  env FIELD_LIST_JSON="$FIELD_NO_START" \
    bash "$SCRIPT" undated --owner o --project 6 -R o/r
expect_rc_grep 1 \
  "error: project #6 has no 'Start date'/'Target date' fields - run 'setup-project.sh init' first" \
  "undated exits 1 pointing to init when Target date field is missing" \
  env FIELD_LIST_JSON="$FIELD_NO_TARGET" \
    bash "$SCRIPT" undated --owner o --project 6 -R o/r

# --- undated fails closed on truncated item-list without suggesting --limit -
cat > "$WORK/items-truncated.json" <<'JSON'
{
  "items": [
    {
      "id": "PVTI_1",
      "kind": "Task",
      "repository": "https://github.com/o/r",
      "status": "Todo",
      "title": "First item",
      "content": {
        "body": "",
        "number": 1,
        "repository": "o/r",
        "title": "First item",
        "type": "Issue",
        "url": "https://github.com/o/r/issues/1"
      }
    }
  ],
  "totalCount": 50
}
JSON
: > "$WORK/trunc-list.log"
: > "$WORK/trunc-add.log"
: > "$WORK/trunc-edit.log"
: > "$WORK/trunc-field.log"
out=$(run_undated "$WORK/items-truncated.json" "$WORK/trunc-list.log" \
  "$WORK/trunc-add.log" "$WORK/trunc-edit.log" "$WORK/trunc-field.log")
rc=$?
if [ "$rc" -eq 1 ] \
   && printf '%s\n' "$out" | grep -Fxq "error: project #6 has 50 items but only 1 were read; unable to produce a complete undated listing." \
   && ! printf '%s\n' "$out" | grep -q -- '--limit' \
   && ! printf '%s\n' "$out" | grep -q 'lack a Start or Target date' \
   && ! printf '%s\n' "$out" | grep -q '^#1 ' \
   && [ ! -s "$WORK/trunc-add.log" ] \
   && [ ! -s "$WORK/trunc-edit.log" ]; then
  t_ok "undated exits 1 on truncated item-list without partial listing or --limit hint"
else
  t_fail "undated exits 1 on truncated item-list without partial listing or --limit hint (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

# --- undated bad arguments and subcommand dispatch exit 2 ------------------
expect_rc_grep 2 'undated requires --project' \
  "undated without --project exits 2" \
  bash "$SCRIPT" undated --owner o -R o/r
expect_rc_grep 2 'error: --project must be a number, got: abc' \
  "undated rejects non-numeric --project with exit 2" \
  bash "$SCRIPT" undated --owner o --project abc -R o/r
expect_rc_grep 2 'unknown argument for undated: --limit' \
  "undated rejects unsupported --limit option with exit 2" \
  bash "$SCRIPT" undated --owner o --project 6 --limit 50 -R o/r
expect_rc_grep 2 'missing subcommand \(init, add, dates or undated\)' \
  "missing-subcommand usage names undated" \
  bash "$SCRIPT"

# --- help text documents undated and owner-approved proposals in ASCII -----
out=$(bash "$SCRIPT" --help 2>&1)
rc=$?
if [ "$rc" -eq 0 ] \
   && printf '%s\n' "$out" | grep -q 'setup-project.sh undated' \
   && printf '%s\n' "$out" | grep -q 'owner' \
   && ! printf '%s\n' "$out" | grep -q 'only when real schedule spans exist' \
   && ! printf '%s\n' "$out" | grep -q 'without inventing dates' \
   && ! printf '%s\n' "$out" | LC_ALL=C grep -q '[^ -~]'; then
  t_ok "help text documents undated and proposal rule in ASCII without retired wording"
else
  t_fail "help text documents undated and proposal rule in ASCII without retired wording (rc=$rc)"
  printf '%s\n' "$out" | sed 's/^/    # /'
fi

t_summary
