#!/usr/bin/env bash
# plan-health.sh -- read-only health check for open Epics missing a fresh closeout record.

set -euo pipefail

print_help() {
  cat <<'EOF'
Usage:
  plan-health.sh [-R owner/repo]
    -R, --repo owner/repo  Target repository. Default: the literal REST placeholders
                           repos/{owner}/{repo}, resolved by gh from the current
                           directory's repository (or GH_REPO).
    -h, --help             Print usage on stdout and exit 0 without any GitHub call.

Behavior:
  Strictly read-only and GET-only (REST GET via gh api --paginate --slurp).
  Never closes, edits, comments on, or labels any issue or pull request.

  Checks sub-issue state on open issues labeled type:epic (pull-request merge
  state is not queried separately). An open Epic is wrap-up eligible iff it has
  at least one sub-issue and every sub-issue has state == "closed". Epics with
  zero sub-issues or any open sub-issue are not flagged.

  Closeout marker and freshness rule:
  A valid closeout record is an Epic comment whose body begins on line 1 with
  the literal prefix "## Epic closeout: " (no leading blank line or greeting)
  and whose created_at is >= max(closed_at) across all sub-issues of that Epic.

  Link hygiene:
  Script-authored lines always place #<n> ahead of state words, and echoed
  checklist text neutralizes auto-closing keywords before issue or URL
  references by inserting "[no-auto-close] ".

Exit codes:
  0  No open Epic is flagged (including zero open Epics)
  1  At least one open Epic is wrap-up eligible without a fresh closeout record
  2  Bad CLI usage or missing dependency (gh, jq)
  3  Uncheckable: failed, incomplete, or malformed API read (stdout is empty)
EOF
}

usage_err() {
  printf 'plan-health: usage error - %s\n' "$1" >&2
  exit 2
}

uncheckable() {
  printf 'plan-health: UNCHECKABLE - %s\n' "$1" >&2
  exit 3
}

if [[ "$#" -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  print_help
  exit 0
fi

REPO=""
REPO_SET=0
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -R|--repo)
      [[ "$REPO_SET" -eq 0 ]] || usage_err "duplicate $1 option"
      [[ "$#" -ge 2 && -n "$2" ]] || usage_err "$1 requires owner/repo"
      repo_name="${2#*/}"
      if [[ ! "$2" =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$ || "$repo_name" == "." || "$repo_name" == ".." ]]; then
        usage_err "invalid repository format; expected owner/repo"
      fi
      REPO="$2"
      REPO_SET=1
      shift 2
      ;;
    -h|--help)
      usage_err "help flag cannot be combined with other arguments"
      ;;
    *)
      usage_err "unrecognized option or positional argument; see --help"
      ;;
  esac
done

for tool in gh jq; do
  command -v "$tool" >/dev/null 2>&1 || usage_err "required tool not found: $tool"
done

if [[ "$REPO_SET" -eq 1 ]]; then
  REPO_PATH="repos/$REPO"
else
  REPO_PATH='repos/{owner}/{repo}'
fi

# Sole executable gh call site: strictly REST GET.
api_get() {
  gh api "$@" --method GET
}

# Literal jq helpers shared across validations and formatting.
# shellcheck disable=SC2016
JQ_LIB='
  def valid_pos_int:
    type == "number" and . > 0 and . == floor and . <= 9007199254740991;
  def valid_nonneg_int:
    type == "number" and . >= 0 and . == floor and . <= 9007199254740991;
  def valid_stamp:
    type == "string"
    and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")
    and (. as $orig | try ((fromdateiso8601 | todateiso8601) == $orig) catch false);
  def repo_from_url:
    if type != "string" or test("[\\r\\n]") then null
    else
      (capture("/repos/(?<owner>[A-Za-z0-9_.-]+)/(?<repo>[A-Za-z0-9_.-]+)\\z") // null)
      | if . == null or .owner == "." or .owner == ".." or .repo == "." or .repo == ".." then null
        else "\(.owner)/\(.repo)"
        end
    end;
  def neutralize:
    gsub("[\\x00-\\x08\\x0b-\\x1f\\x7f]"; "")
    | sub("[ \\t]+\\z"; "")
    | gsub("(?<kw>(?i)(?<![A-Za-z0-9_])(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?[ \\t]+)(?=(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]|https?://)"; "\(.kw)[no-auto-close] ");
  def body_items:
    (if . == null then "" else . end)
    | split("\n")
    | map(sub("\\r\\z"; ""))
    | reduce .[] as $line (
        {section: "", items: []};
        if ($line | test("\\A#{1,6}[ \\t]+")) then
          if ($line | test("\\A##{1,2}[ \\t]+Success criteria")) then .section = "Success criteria"
          elif ($line | test("\\A##{1,2}[ \\t]+Deferred from onboarding")) then .section = "Deferred from onboarding"
          else .section = ""
          end
        elif (.section != "" and ($line | test("\\A[ \\t]*-[ \\t]*\\[[ \\t]\\][ \\t]+"))) then
          ($line | sub("\\A[ \\t]*-[ \\t]*\\[[ \\t]\\][ \\t]+"; "") | neutralize) as $txt
          | .items += ["  disposition required - \(.section): \($txt)"]
        else .
        end
      )
    | .items;
'

MERGED_JSON=""
fetch_merged_array() {
  local label="$1" endpoint="$2" raw="" rc=0
  raw=$(api_get "$endpoint" --paginate --slurp 2>/dev/null) || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    uncheckable "$label API read failed (exit $rc)"
  fi
  if ! printf '%s\n' "$raw" | jq -se 'length == 1' >/dev/null 2>&1; then
    uncheckable "$label response is malformed JSON or not a single document"
  fi
  if ! printf '%s\n' "$raw" | jq -e '
    type == "array" and length > 0
    and all(.[]; type == "array" and length <= 100)
    and all(.[0:-1][]; length == 100)
  ' >/dev/null 2>&1; then
    uncheckable "$label response has invalid or incomplete page structure"
  fi
  MERGED_JSON=$(printf '%s\n' "$raw" | jq 'add') \
    || uncheckable "$label page merge failed"
  if ! printf '%s\n' "$MERGED_JSON" | jq -e "$JQ_LIB"'
    type == "array"
    and all(.[]; type == "object" and (.id | valid_pos_int))
    and ([.[].id] | length == (unique | length))
  ' >/dev/null 2>&1; then
    uncheckable "$label items have missing, invalid, or duplicate id"
  fi
}

fetch_merged_array "open type:epic issues" "${REPO_PATH}/issues?state=open&labels=type:epic&per_page=100"
CANDIDATE_ITEMS=$(printf '%s\n' "$MERGED_JSON" | jq '[.[] | select((has("pull_request") | not) or .pull_request == null)]')

if ! printf '%s\n' "$CANDIDATE_ITEMS" | jq -e "$JQ_LIB"'
  all(.[];
    (.number | valid_pos_int)
    and .state == "open"
    and (.comments | valid_nonneg_int)
    and ((has("body") | not) or .body == null or (.body | type == "string"))
    and ((.repository_url | repo_from_url) != null)
    and (
      (has("sub_issues_summary") | not)
      or .sub_issues_summary == null
      or (
        (.sub_issues_summary | type == "object")
        and ((.sub_issues_summary | has("total") | not) or (.sub_issues_summary.total | valid_nonneg_int))
      )
    )
  )
  and ([.[].number] | length == (unique | length))
' >/dev/null 2>&1; then
  uncheckable "open Epic item failed metadata or sub_issues_summary validation"
fi

EPICS_JSON=$(printf '%s\n' "$CANDIDATE_ITEMS" | jq 'sort_by(.number)')
OPEN_COUNT=$(printf '%s\n' "$EPICS_JSON" | jq 'length')

FLAGGED_COUNT=0
REPORT_LINES=""

for ((idx = 0; idx < OPEN_COUNT; idx++)); do
  epic_json=$(printf '%s\n' "$EPICS_JSON" | jq -c ".[$idx]")
  epic_num=$(printf '%s\n' "$epic_json" | jq -r '.number')
  epic_comments=$(printf '%s\n' "$epic_json" | jq -r '.comments')
  expected_total=$(printf '%s\n' "$epic_json" | jq -r '
    if (has("sub_issues_summary") and (.sub_issues_summary | type == "object") and (.sub_issues_summary | has("total")))
    then (.sub_issues_summary.total | tostring)
    else "none"
    end
  ')

  fetch_merged_array "Epic #$epic_num sub-issues" "${REPO_PATH}/issues/${epic_num}/sub_issues?per_page=100"
  SUB_JSON="$MERGED_JSON"
  sub_total=$(printf '%s\n' "$SUB_JSON" | jq 'length')

  if [[ "$expected_total" != "none" && "$sub_total" -ne "$expected_total" ]]; then
    uncheckable "Epic #$epic_num enumerated sub-issue count ($sub_total) does not match sub_issues_summary.total ($expected_total)"
  fi

  if ! printf '%s\n' "$SUB_JSON" | jq -e "$JQ_LIB"'
    all(.[];
      (.number | valid_pos_int)
      and (.state == "open" or .state == "closed")
      and ((.repository_url | repo_from_url) != null)
    )
  ' >/dev/null 2>&1; then
    uncheckable "Epic #$epic_num sub-issue item has invalid number, state, or repository_url"
  fi

  if ! printf '%s\n' "$SUB_JSON" | jq -e '
    all(.[];
      (has("state_reason") | not)
      or .state_reason == null
      or (.state_reason | type == "string" and test("\\A[a-z_]+\\z"))
    )
  ' >/dev/null 2>&1; then
    uncheckable "Epic #$epic_num sub-issue has invalid state_reason token"
  fi

  if ! printf '%s\n' "$SUB_JSON" | jq -e "$JQ_LIB"'
    all(.[] | select(.state == "closed"); has("closed_at") and (.closed_at | valid_stamp))
  ' >/dev/null 2>&1; then
    uncheckable "Epic #$epic_num closed sub-issue has missing or invalid closed_at timestamp"
  fi

  closed_count=$(printf '%s\n' "$SUB_JSON" | jq '[.[] | select(.state == "closed")] | length')
  if [[ "$sub_total" -eq 0 || "$closed_count" -lt "$sub_total" ]]; then
    continue
  fi

  max_closed_at=$(printf '%s\n' "$SUB_JSON" | jq -r '[.[].closed_at] | max')

  fetch_merged_array "Epic #$epic_num comments" "${REPO_PATH}/issues/${epic_num}/comments?per_page=100"
  COMMENTS_JSON="$MERGED_JSON"
  comment_count=$(printf '%s\n' "$COMMENTS_JSON" | jq 'length')

  if [[ "$comment_count" -ne "$epic_comments" ]]; then
    uncheckable "Epic #$epic_num enumerated comment count ($comment_count) does not match Epic comments count ($epic_comments)"
  fi

  if ! printf '%s\n' "$COMMENTS_JSON" | jq -e "$JQ_LIB"'
    all(.[]; (.body | type == "string") and (.created_at | valid_stamp))
  ' >/dev/null 2>&1; then
    uncheckable "Epic #$epic_num comment has invalid body or created_at timestamp"
  fi

  verdict=$(printf '%s\n' "$COMMENTS_JSON" | jq -r --arg max_closed "$max_closed_at" '
    [.[] | select(.body | startswith("## Epic closeout: ")) | .created_at]
    | if length == 0 then "missing\t"
      else (max) as $newest
        | if $newest >= $max_closed then "fresh\t\($newest)"
          else "stale\t\($newest)"
          end
      end
  ')
  closeout_status="${verdict%%$'\t'*}"
  newest_record="${verdict#*$'\t'}"

  if [[ "$closeout_status" == "fresh" ]]; then
    continue
  fi

  FLAGGED_COUNT=$((FLAGGED_COUNT + 1))
  block=$(printf '%s\n%s\n' "$epic_json" "$SUB_JSON" | jq -sr \
    --arg status "$closeout_status" \
    --arg newest "$newest_record" \
    --arg max_closed "$max_closed_at" \
    "$JQ_LIB"'
      .[0] as $epic
      | .[1] as $subs
      | ($epic.repository_url | repo_from_url | ascii_downcase) as $epic_repo
      | ($subs | length | tostring) as $t
      | [
          "Epic #\($epic.number) (open; \($t)/\($t) sub-issues closed; closeout: \($status))",
          (if $status == "stale" then
            "  stale closeout - newest record \($newest) predates the latest sub-issue closure \($max_closed)"
           else empty end),
          ((if ($epic | has("body")) and $epic.body != null then $epic.body else "" end) | body_items[]),
          (
            $subs[]
            | (if (has("state_reason") | not) or .state_reason == null then "none" else .state_reason end) as $sr
            | select($sr != "completed")
            | (.repository_url | repo_from_url) as $sub_repo
            | (if ($sub_repo | ascii_downcase) == $epic_repo then "#\(.number)" else "\($sub_repo)#\(.number)" end) as $ref
            | "  review - sub-issue \($ref) state_reason: \($sr)"
          )
        ]
      | join("\n")
    ')
  REPORT_LINES+="${block}"$'\n'
done

if [[ "$FLAGGED_COUNT" -eq 0 ]]; then
  printf 'plan-health: OK - %s open Epic(s) checked; none is wrap-up eligible without a fresh closeout record.\n' "$OPEN_COUNT"
  exit 0
fi

printf '%s' "$REPORT_LINES"
printf 'plan-health: FLAGGED - %s of %s open Epic(s) wrap-up eligible without a fresh closeout record.\n' "$FLAGGED_COUNT" "$OPEN_COUNT"
printf 'Route each closure decision to the responsible Epic orchestrator session or the human owner; plan-health is read-only and never closes or edits issues.\n'
exit 1
