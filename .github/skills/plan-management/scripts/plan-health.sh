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

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/plan-health.XXXXXX" 2>/dev/null) \
  || uncheckable "temporary workspace creation failed"
[[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] \
  || uncheckable "temporary workspace is unavailable"
trap 'rm -rf "$WORK_DIR"' EXIT
WORK_TAG="${WORK_DIR##*.}"

if [[ "$REPO_SET" -eq 1 ]]; then
  REPO_PATH="repos/$REPO"
else
  REPO_PATH='repos/{owner}/{repo}'
fi

# Sole executable gh call site: strictly REST GET.
api_get() {
  gh api "$@" --method GET
}

# jq variables ($m, $all, $flen, $orig, $line, $txt, etc.) stay literal for jq.
# shellcheck disable=SC2016
JQ_LIB='
  def is_json_object:
    type == "object" and (has($nk) | not);
  def num_lexeme:
    if type == "object" and length == 1 and has($nk) and (.[$nk] | type == "string")
    then .[$nk]
    else null
    end;
  def canon_nonneg_int:
    num_lexeme
    | if . == null then null
      else
        (capture("\\A(?<neg>-?)(?<i>0|[1-9][0-9]*)(?:\\.(?<f>[0-9]+))?(?:[eE](?<es>[+-]?)(?<ed>[0-9]+))?\\z") // null) as $m
        | if $m == null or $m.neg == "-" then null
          else
            ($m.i + ($m.f // "")) as $all
            | if ($all | test("\\A0+\\z")) then "0"
              else
                (($m.f // "") | length) as $flen
                | (($m.ed // "") | sub("\\A0+"; "")) as $ed_clean
                | if $ed_clean == "" then
                    if $flen == 0 then $m.i
                    elif (($m.f // "") | test("\\A0+\\z")) and $m.i != "0" then $m.i
                    else null
                    end
                  elif $m.es == "-" then
                    if ($ed_clean | length) > 9 then null
                    else
                      ($flen + ($ed_clean | tonumber)) as $tfrac
                      | if $tfrac >= ($all | length) then null
                        elif ($all[($all | length) - $tfrac:] | test("\\A0+\\z")) then
                          ($all[0:($all | length) - $tfrac] | sub("\\A0+"; ""))
                        else null
                        end
                    end
                  else
                    if ($ed_clean | length) > 6 then null
                    else
                      ($ed_clean | tonumber) as $exp
                      | if $exp >= $flen then
                          (($all + (("0" * ($exp - $flen)) // "")) | sub("\\A0+"; ""))
                        else
                          ($flen - $exp) as $rem
                          | if ($all[($all | length) - $rem:] | test("\\A0+\\z")) then
                              ($all[0:($all | length) - $rem] | sub("\\A0+"; ""))
                            else null
                            end
                        end
                    end
                  end
              end
          end
      end;
  def canon_pos_int:
    canon_nonneg_int | if . == null or . == "0" then null else . end;
  def valid_pos_int:
    canon_pos_int != null;
  def valid_nonneg_int:
    canon_nonneg_int != null;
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
    gsub("(?![\\t])\\p{Cc}"; "")
    | sub("[[:space:]]+\\z"; "")
    | gsub("(?i)(?<kw>(?<![A-Za-z0-9_])(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?[[:space:]]+)(?=(?:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]|https?://)"; "\(.kw)[no-auto-close] ");
  def body_items:
    (if . == null then "" else . end)
    | split("\n")
    | map(sub("\\r\\z"; ""))
    | reduce .[] as $line (
        {section: "", items: []};
        if ($line | test("\\A#{1,6}[[:space:]]+")) then
          if ($line | test("\\A##{1,2}[[:space:]]+Success criteria")) then .section = "Success criteria"
          elif ($line | test("\\A##{1,2}[[:space:]]+Deferred from onboarding")) then .section = "Deferred from onboarding"
          else .section = ""
          end
        elif (.section != "" and ($line | test("\\A[[:space:]]*-[[:space:]]*\\[[[:space:]]\\][[:space:]]+"))) then
          ($line | sub("\\A[[:space:]]*-[[:space:]]*\\[[[:space:]]\\][[:space:]]+"; "") | neutralize) as $txt
          | .items += ["  disposition required - \(.section): \($txt)"]
        else .
        end
      )
    | .items;
'

MERGED_JSON=""
CURRENT_NK=""
fetch_merged_array() {
  local label="$1" endpoint="$2"
  local raw_file="$WORK_DIR/raw.json" utf8_file="$WORK_DIR/utf8.check" lex_file="$WORK_DIR/lex.json"
  local rc=0 nk_seq=0
  : > "$raw_file"
  api_get "$endpoint" --paginate --slurp >"$raw_file" 2>/dev/null || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    uncheckable "$label API read failed (exit $rc)"
  fi
  local raw_bytes non_nul_bytes
  raw_bytes=$(wc -c < "$raw_file" | tr -d '[:space:]')
  non_nul_bytes=$(LC_ALL=C tr -d '\000' < "$raw_file" | wc -c | tr -d '[:space:]')
  if [[ "$raw_bytes" -eq 0 || "$raw_bytes" -ne "$non_nul_bytes" ]]; then
    uncheckable "$label response is empty or contains NUL bytes"
  fi
  if ! jq -Rrsj '.' "$raw_file" >"$utf8_file" 2>/dev/null || ! cmp -s "$raw_file" "$utf8_file"; then
    uncheckable "$label response contains invalid UTF-8 byte sequence"
  fi
  if ! jq -se 'length == 1' "$raw_file" >/dev/null 2>&1; then
    uncheckable "$label response is malformed JSON or not a single document"
  fi
  local rfc8259_re='\A(?>(?:[ \t\r\n]++|[\[\]{}:,]|(?:true|false|null)(?=[ \t\r\n,\]\}]|\z)|"(?>(?:[^"\\\x00-\x1f]++|\\(?:["\\/bfnrt]|u[0-9A-Fa-f]{4}))*+)"|-?(?:0|[1-9][0-9]*+)(?:\.[0-9]++)?+(?:[eE][+-]?+[0-9]++)?+(?=[ \t\r\n,\]\}]|\z))*+)\z'
  if ! jq -Rse --arg re "$rfc8259_re" 'test($re)' "$raw_file" >/dev/null 2>&1; then
    uncheckable "$label response violates strict RFC 8259 JSON token syntax"
  fi
  if ! jq -e '
    type == "array" and length > 0
    and all(.[]; type == "array" and length <= 100)
    and all(.[0:-1][]; length == 100)
  ' "$raw_file" >/dev/null 2>&1; then
    uncheckable "$label response has invalid or incomplete page structure"
  fi
  CURRENT_NK="__ph_num_${WORK_TAG}_${nk_seq}__"
  while grep -Fq "$CURRENT_NK" "$raw_file"; do
    nk_seq=$((nk_seq + 1))
    CURRENT_NK="__ph_num_${WORK_TAG}_${nk_seq}__"
  done
  # $nk in the jq filter refers to the --arg binding, not a shell variable.
  # shellcheck disable=SC2016
  jq -Rrs --arg nk "$CURRENT_NK" '
    gsub("(?<str>\"(?>(?:[^\"\\\\\\x00-\\x1f]++|\\\\(?:[\"\\\\/bfnrt]|u[0-9A-Fa-f]{4}))*+)\")|(?<num>-?(?:0|[1-9][0-9]*+)(?:\\.[0-9]++)?+(?:[eE][+-]?+[0-9]++)?+)";
      if .str != null then .str else {($nk): .num} | tojson end)
  ' "$raw_file" >"$lex_file" \
    || uncheckable "$label lexical number preservation failed"
  MERGED_JSON=$(jq 'add' "$lex_file") \
    || uncheckable "$label page merge failed"
  if ! printf '%s\n' "$MERGED_JSON" | jq -e --arg nk "$CURRENT_NK" "$JQ_LIB"'
    type == "array"
    and all(.[]; is_json_object and (.id | valid_pos_int))
    and ([.[].id | canon_pos_int] | length == (unique | length))
  ' >/dev/null 2>&1; then
    uncheckable "$label items have missing, invalid, or duplicate id"
  fi
}

fetch_merged_array "open type:epic issues" "${REPO_PATH}/issues?state=open&labels=type:epic&per_page=100"
EPICS_NK="$CURRENT_NK"
CANDIDATE_ITEMS=$(printf '%s\n' "$MERGED_JSON" | jq '[.[] | select((has("pull_request") | not) or .pull_request == null)]')

if ! printf '%s\n' "$CANDIDATE_ITEMS" | jq -e --arg nk "$EPICS_NK" "$JQ_LIB"'
  all(.[];
    (.number | valid_pos_int)
    and .state == "open"
    and (.comments | valid_nonneg_int)
    and (has("body") and (.body == null or (.body | type == "string")))
    and ((.repository_url | repo_from_url) != null)
    and (
      (has("sub_issues_summary") | not)
      or .sub_issues_summary == null
      or (
        (.sub_issues_summary | is_json_object)
        and ((.sub_issues_summary | has("total") | not) or (.sub_issues_summary.total | valid_nonneg_int))
      )
    )
  )
  and ([.[].number | canon_pos_int] | length == (unique | length))
' >/dev/null 2>&1; then
  uncheckable "open Epic item failed metadata, body, or sub_issues_summary validation"
fi

EPICS_JSON=$(printf '%s\n' "$CANDIDATE_ITEMS" | jq --arg nk "$EPICS_NK" "$JQ_LIB"'
  sort_by(.number | canon_pos_int | [length, .])
')
OPEN_COUNT=$(printf '%s\n' "$EPICS_JSON" | jq 'length')

FLAGGED_COUNT=0
REPORT_LINES=""

for ((idx = 0; idx < OPEN_COUNT; idx++)); do
  epic_json=$(printf '%s\n' "$EPICS_JSON" | jq -c ".[$idx]")
  epic_num=$(printf '%s\n' "$epic_json" | jq -r --arg nk "$EPICS_NK" "$JQ_LIB"' .number | canon_pos_int')
  epic_comments=$(printf '%s\n' "$epic_json" | jq -r --arg nk "$EPICS_NK" "$JQ_LIB"' .comments | canon_nonneg_int')
  expected_total=$(printf '%s\n' "$epic_json" | jq -r --arg nk "$EPICS_NK" "$JQ_LIB"'
    if (has("sub_issues_summary") and (.sub_issues_summary | is_json_object) and (.sub_issues_summary | has("total")))
    then (.sub_issues_summary.total | canon_nonneg_int)
    else "none"
    end
  ')

  fetch_merged_array "Epic #$epic_num sub-issues" "${REPO_PATH}/issues/${epic_num}/sub_issues?per_page=100"
  SUB_NK="$CURRENT_NK"
  SUB_JSON="$MERGED_JSON"
  sub_total=$(printf '%s\n' "$SUB_JSON" | jq 'length')

  if [[ "$expected_total" != "none" && "$sub_total" != "$expected_total" ]]; then
    uncheckable "Epic #$epic_num enumerated sub-issue count ($sub_total) does not match sub_issues_summary.total ($expected_total)"
  fi

  if ! printf '%s\n' "$SUB_JSON" | jq -e --arg nk "$SUB_NK" "$JQ_LIB"'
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

  if ! printf '%s\n' "$SUB_JSON" | jq -e --arg nk "$SUB_NK" "$JQ_LIB"'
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
  COMMENTS_NK="$CURRENT_NK"
  COMMENTS_JSON="$MERGED_JSON"
  comment_count=$(printf '%s\n' "$COMMENTS_JSON" | jq 'length')

  if [[ "$comment_count" != "$epic_comments" ]]; then
    uncheckable "Epic #$epic_num enumerated comment count ($comment_count) does not match Epic comments count ($epic_comments)"
  fi

  if ! printf '%s\n' "$COMMENTS_JSON" | jq -e --arg nk "$COMMENTS_NK" "$JQ_LIB"'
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
    --arg nk "$SUB_NK" \
    --arg enum "$epic_num" \
    --arg status "$closeout_status" \
    --arg newest "$newest_record" \
    --arg max_closed "$max_closed_at" \
    "$JQ_LIB"'
      .[0] as $epic
      | .[1] as $subs
      | ($epic.repository_url | repo_from_url | ascii_downcase) as $epic_repo
      | ($subs | length | tostring) as $t
      | [
          "Epic #\($enum) (open; \($t)/\($t) sub-issues closed; closeout: \($status))",
          (if $status == "stale" then
            "  stale closeout - newest record \($newest) predates the latest sub-issue closure \($max_closed)"
           else empty end),
          ((if $epic.body != null then $epic.body else "" end) | body_items[]),
          (
            $subs[]
            | (if (has("state_reason") | not) or .state_reason == null then "none" else .state_reason end) as $sr
            | select($sr != "completed")
            | (.repository_url | repo_from_url) as $sub_repo
            | (.number | canon_pos_int) as $snum
            | (if ($sub_repo | ascii_downcase) == $epic_repo then "#\($snum)" else "\($sub_repo)#\($snum)" end) as $ref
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
