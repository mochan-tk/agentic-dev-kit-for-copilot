#!/usr/bin/env bash
# copilot-review.sh -- observe or preview/request GitHub Copilot code review.
#
# Synopsis:
#   copilot-review.sh status  --pr <n> [-R <owner/repo>]
#   copilot-review.sh request --pr <n> [-R <owner/repo>] [--effort <lite|balanced|max|adaptive>] [--execute]
#   copilot-review.sh --help
#
# Exit codes:
#   0  completed head review observed (status), preview printed (request), or
#      request accepted/already pending (request --execute: HTTP 201 or 409)
#   1  requested, stale, or not-requested (status); or unavailable on non-2xx
#      response (request --execute)
#   2  usage error, invalid argument, or missing gh/jq dependency
#   3  uncheckable (API read failure, malformed JSON, head race, reviewer
#      identity disagreement, repository mismatch, or unknown POST outcome)
#
# Safety and privacy:
#   - Default mode is strictly GET-only; only literal --execute sends one POST,
#     never retried.
#   - API payloads stay in memory and are never written to disk; review prose
#     (.body) is never selected or printed.
#   - Copilot findings and approvals remain advisory under kit policy.

set -euo pipefail

usage() {
  printf '%s\n' \
    'Usage:' \
    '  copilot-review.sh status  --pr <n> [-R <owner/repo>]' \
    '  copilot-review.sh request --pr <n> [-R <owner/repo>] [--effort <lite|balanced|max|adaptive>] [--execute]' \
    '  copilot-review.sh --help' \
    '' \
    'Subcommands:' \
    '  status   Observe head-bound Copilot code review state (GET-only).' \
    '  request  Preview the Copilot code review request endpoint (GET-only by' \
    '           default), or send one POST when --execute is explicitly supplied.' \
    '' \
    'Options:' \
    '  --pr <n>             Pull request number (positive integer, required).' \
    '  -R <owner/repo>      Target repository; defaults to checkout repository.' \
    '  --effort <level>     Optional effort for request: lite, balanced, max, adaptive.' \
    '  --execute            Send one POST request (request subcommand only).' \
    '  --help               Print this help text and exit 0.' \
    '' \
    'Exit codes:' \
    '  0  Success state (status completed, request preview, execute 201/409).' \
    '  1  Determined non-success state (requested, stale, not-requested, unavailable).' \
    '  2  Usage error, invalid argument, or missing gh/jq.' \
    '  3  Uncheckable state (read error, malformed payload, head race, disagreement).'
}

die_usage() {
  echo "copilot-review.sh: error: $*" >&2
  exit 2
}

die_uncheckable() {
  echo "copilot-review.sh: uncheckable: $*" >&2
  exit 3
}

valid_repo_slug() {
  local val="$1" owner name
  case "$val" in
    */*) ;;
    *) return 1 ;;
  esac
  owner="${val%%/*}"
  name="${val#*/}"
  case "$name" in
    */*) return 1 ;;
  esac
  case "$owner" in
    ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  case "$name" in
    ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  return 0
}

# validate_pr_payload <raw_json> <pr_num> <want_repo_or_empty>
# Prints three lines on stdout:
#   1: base.repo.full_name
#   2: head.sha
#   3: pending_copilot ("1" or "0")
validate_pr_payload() {
  local raw="$1" pr_num="$2" want_repo="$3"
  printf '%s' "$raw" | jq -rs \
    --arg pr "$pr_num" \
    --arg want_repo "$want_repo" \
    '
    def is_int: (type == "number") and (floor == .);
    def valid_slug:
      (type == "string")
      and test("\\A[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\\z")
      and (split("/") | (.[0] != "." and .[0] != ".." and .[1] != "." and .[1] != ".."));
    def valid_req_reviewer:
      (type == "object")
      and ((has("login") | not) or .login == null or ((.login | type) == "string" and (.login | length) > 0 and (.login | test("\\A[^[:cntrl:]]+\\z"))))
      and ((has("id") | not) or .id == null or (.id | is_int))
      and (((.login | type) == "string" and (.login | length) > 0) or (.id | is_int));

    if length != 1 then error("expected single JSON document") else .[0] end
    | if type != "object" then error("PR payload is not an object") else . end
    | if ((.number | is_int) and ((.number | tostring) == $pr)) | not then
        error("PR number mismatch")
      else . end
    | if ((.head | type) == "object" and (.head.sha | type) == "string" and (.head.sha | test("\\A[0-9a-f]{40}\\z"))) | not then
        error("invalid head.sha")
      else . end
    | if ((.base | type) == "object" and (.base.repo | type) == "object" and (.base.repo.full_name | valid_slug)) | not then
        error("invalid base.repo.full_name")
      else . end
    | if ($want_repo != "") and ((.base.repo.full_name | ascii_downcase) != ($want_repo | ascii_downcase)) then
        error("repository mismatch")
      else . end
    | if (has("requested_reviewers") and (.requested_reviewers | type) == "array" and all(.requested_reviewers[]; valid_req_reviewer)) | not then
        error("invalid requested_reviewers")
      else . end
    | .base.repo.full_name,
      .head.sha,
      (if any(.requested_reviewers[]; (.login == "copilot-pull-request-reviewer[bot]") or (.id == 175728472)) then "1" else "0" end)
    ' 2>/dev/null
}

# evaluate_reviews <raw_slurped_json> <head_sha> <pending_copilot:0|1>
# Prints five lines on stdout:
#   1: exit_code ("0" or "1")
#   2: state
#   3: review_state
#   4: reviewed_sha
#   5: effort_observed
evaluate_reviews() {
  local raw="$1" head_sha="$2" pending="$3"
  printf '%s' "$raw" | jq -rs \
    --arg head_sha "$head_sha" \
    --arg pending "$pending" \
    '
    def is_int: (type == "number") and (floor == .);
    def valid_calendar_ymd($y; $m; $d):
      ($m >= 1 and $m <= 12 and $d >= 1) and (
        if ($m == 4 or $m == 6 or $m == 9 or $m == 11) then $d <= 30
        elif $m == 2 then
          if (($y % 4 == 0) and (($y % 100 != 0) or ($y % 400 == 0))) then $d <= 29
          else $d <= 28 end
        else $d <= 31 end
      );
    def valid_iso_utc:
      (type == "string")
      and test("\\A[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:([0-5][0-9]|60)(\\.[0-9]+)?Z\\z")
      and (
        capture("\\A(?<y>[0-9]{4})-(?<m>[0-9]{2})-(?<d>[0-9]{2})T")
        | valid_calendar_ymd((.y | tonumber); (.m | tonumber); (.d | tonumber))
      );
    def norm_ts:
      if contains(".") then
        capture("\\A(?<base>[^.]+)\\.(?<frac>[0-9]+)Z\\z")
        | [ .base, (.frac | sub("0+\\z"; "")) ]
      else
        [ sub("Z\\z"; ""), "" ]
      end;
    def valid_base_entry:
      (type == "object")
      and (.id | is_int)
      and ((.user | type) == "object" and (.user.login | type) == "string" and (.user.login | length) > 0 and (.user.login | test("\\A[^[:cntrl:]]+\\z")))
      and ((has("is_copilot_code_review") | not) or .is_copilot_code_review == null or (.is_copilot_code_review | type) == "boolean");
    def valid_counted_entry:
      ((.commit_id | type) == "string" and (.commit_id | test("\\A[0-9a-f]{40}\\z")))
      and ((.state | type) == "string" and (.state | test("\\A[A-Z_]+\\z")))
      and (.submitted_at | valid_iso_utc)
      and (
        (has("copilot_code_review_effort") | not)
        or .copilot_code_review_effort == null
        or ((.copilot_code_review_effort | type) == "string" and (.copilot_code_review_effort | test("\\A[A-Za-z0-9_-]+\\z")))
      );

    if length != 1 then error("expected single slurped JSON array") else .[0] end
    | if (type == "array" and length >= 1 and all(.[]; type == "array")) | not then
        error("expected non-empty array of page arrays")
      else [ .[][] ] end
    | if all(.[]; valid_base_entry) | not then error("malformed review entry") else . end
    | if (([.[].id] | length) != ([.[].id] | unique | length)) then error("duplicate review id") else . end
    | map(
        (.is_copilot_code_review == true) as $a
        | (.user.login == "copilot-pull-request-reviewer[bot]") as $b
        | if ($a != $b) then error("copilot reviewer identity disagreement")
          elif ($a and $b) then
            if valid_counted_entry then
              {
                id: .id,
                state: .state,
                commit_id: .commit_id,
                submitted_at: .submitted_at,
                effort: (.copilot_code_review_effort // "unobserved")
              }
            else
              error("malformed counted copilot review")
            end
          else empty end
      )
    | sort_by([ (.submitted_at | norm_ts), .id ]) as $counted
    | ($counted | map(select(.commit_id == $head_sha))) as $head_counted
    | if ($head_counted | length) > 0 then
        ($head_counted | last) as $ref
        | "0", "completed", $ref.state, $ref.commit_id, $ref.effort
      elif $pending == "1" then
        if ($counted | length) > 0 then
          ($counted | last) as $ref
          | "1", "requested", $ref.state, $ref.commit_id, $ref.effort
        else
          "1", "requested", "-", "-", "unobserved"
        end
      elif ($counted | length) > 0 then
        ($counted | last) as $ref
        | "1", "stale", $ref.state, $ref.commit_id, $ref.effort
      else
        "1", "not-requested", "-", "-", "unobserved"
      end
    ' 2>/dev/null
}

# extract_unavailable_reason <body_text>
extract_unavailable_reason() {
  local body_text="$1" parsed=""
  parsed="$(printf '%s' "$body_text" | jq -rs '
    def clean_reason:
      if type == "string" then
        explode
        | map(if (. == 9 or . == 10 or . == 13) then 32 else . end | select(. >= 32 and . <= 126))
        | implode
        | gsub(" +"; " ")
        | sub("^ "; "")
        | sub(" $"; "")
        | .[0:200]
        | sub(" $"; "")
      else
        ""
      end;

    if length == 1 and (.[0] | type) == "object" then
      (.[0].failure_reason | clean_reason) as $fr
      | if $fr != "" then $fr
        else
          (.[0].message | clean_reason) as $msg
          | if $msg != "" then $msg else "-" end
        end
    else
      "-"
    end
  ' 2>/dev/null || true)"
  if [ -z "$parsed" ]; then
    printf '%s\n' "-"
  else
    printf '%s\n' "$parsed"
  fi
}

[ "$#" -ge 1 ] || die_usage "missing subcommand (expected status, request, or --help)"

if [ "$#" -eq 1 ] && [ "$1" = "--help" ]; then
  usage
  exit 0
fi

subcmd="$1"
shift

case "$subcmd" in
  status|request) ;;
  *) die_usage "unknown subcommand: $subcmd" ;;
esac

pr=""
repo_arg=""
effort=""
execute=0
seen_pr=0
seen_repo=0
seen_effort=0
seen_execute=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --pr)
      [ "$#" -ge 2 ] || die_usage "--pr requires a numeric argument"
      [ "$seen_pr" -eq 0 ] || die_usage "duplicate --pr option"
      pr="$2"
      case "$pr" in
        ''|0*|*[!0-9]*) die_usage "invalid --pr value: $pr" ;;
      esac
      seen_pr=1
      shift 2
      ;;
    -R)
      [ "$#" -ge 2 ] || die_usage "-R requires an owner/repo argument"
      [ "$seen_repo" -eq 0 ] || die_usage "duplicate -R option"
      repo_arg="$2"
      valid_repo_slug "$repo_arg" || die_usage "invalid -R repository: $repo_arg"
      seen_repo=1
      shift 2
      ;;
    --effort)
      [ "$subcmd" = "request" ] || die_usage "--effort is only supported with request"
      [ "$#" -ge 2 ] || die_usage "--effort requires a value (lite|balanced|max|adaptive)"
      [ "$seen_effort" -eq 0 ] || die_usage "duplicate --effort option"
      effort="$2"
      case "$effort" in
        lite|balanced|max|adaptive) ;;
        *) die_usage "invalid --effort value: $effort (expected lite, balanced, max, or adaptive)" ;;
      esac
      seen_effort=1
      shift 2
      ;;
    --execute)
      [ "$subcmd" = "request" ] || die_usage "--execute is only supported with request"
      [ "$seen_execute" -eq 0 ] || die_usage "duplicate --execute option"
      execute=1
      seen_execute=1
      shift
      ;;
    *)
      die_usage "unknown or unexpected argument: $1"
      ;;
  esac
done

[ "$seen_pr" -eq 1 ] || die_usage "missing required --pr <n>"

command -v gh >/dev/null 2>&1 || die_usage "gh CLI not found on PATH"
command -v jq >/dev/null 2>&1 || die_usage "jq not found on PATH"

first_target="repos/{owner}/{repo}/pulls/$pr"
if [ "$seen_repo" -eq 1 ]; then
  first_target="repos/$repo_arg/pulls/$pr"
fi

if [ "$subcmd" = "status" ]; then
  pr1_raw=""
  pr1_rc=0
  pr1_raw="$(gh api "$first_target" --method GET 2>/dev/null)" || pr1_rc=$?
  [ "$pr1_rc" -eq 0 ] || die_uncheckable "failed to read pull request #$pr"

  pr1_parsed=""
  pr1_val_rc=0
  pr1_parsed="$(validate_pr_payload "$pr1_raw" "$pr" "$repo_arg")" || pr1_val_rc=$?
  [ "$pr1_val_rc" -eq 0 ] && [ -n "$pr1_parsed" ] || die_uncheckable "malformed or mismatched pull request payload"

  NL='
'
  resolved_repo="${pr1_parsed%%"$NL"*}"
  pr1_rest="${pr1_parsed#*"$NL"}"
  head_sha="${pr1_rest%%"$NL"*}"
  pending_cp="${pr1_rest#*"$NL"}"

  rev_raw=""
  rev_rc=0
  rev_raw="$(gh api "repos/$resolved_repo/pulls/$pr/reviews?per_page=100" --paginate --slurp --method GET 2>/dev/null)" || rev_rc=$?
  [ "$rev_rc" -eq 0 ] || die_uncheckable "failed to read reviews for pull request #$pr"

  rev_parsed=""
  rev_val_rc=0
  rev_parsed="$(evaluate_reviews "$rev_raw" "$head_sha" "$pending_cp")" || rev_val_rc=$?
  [ "$rev_val_rc" -eq 0 ] && [ -n "$rev_parsed" ] || die_uncheckable "malformed reviews payload or reviewer identity disagreement"

  status_rc="${rev_parsed%%"$NL"*}"
  rev_rest="${rev_parsed#*"$NL"}"
  obs_state="${rev_rest%%"$NL"*}"
  rev_rest="${rev_rest#*"$NL"}"
  obs_review_state="${rev_rest%%"$NL"*}"
  rev_rest="${rev_rest#*"$NL"}"
  obs_reviewed_sha="${rev_rest%%"$NL"*}"
  obs_effort="${rev_rest#*"$NL"}"

  pr2_raw=""
  pr2_rc=0
  pr2_raw="$(gh api "repos/$resolved_repo/pulls/$pr" --method GET 2>/dev/null)" || pr2_rc=$?
  [ "$pr2_rc" -eq 0 ] || die_uncheckable "failed to re-read pull request #$pr"

  pr2_parsed=""
  pr2_val_rc=0
  pr2_parsed="$(validate_pr_payload "$pr2_raw" "$pr" "$resolved_repo")" || pr2_val_rc=$?
  [ "$pr2_val_rc" -eq 0 ] && [ -n "$pr2_parsed" ] || die_uncheckable "malformed or mismatched final pull request payload"

  final_repo="${pr2_parsed%%"$NL"*}"
  pr2_rest="${pr2_parsed#*"$NL"}"
  final_head_sha="${pr2_rest%%"$NL"*}"
  final_pending="${pr2_rest#*"$NL"}"
  : "$final_repo" "$final_pending"

  [ "$final_head_sha" = "$head_sha" ] || die_uncheckable "pull request head.sha changed during status read ($head_sha -> $final_head_sha)"

  printf 'pr=%s\n' "$pr"
  printf 'head_sha=%s\n' "$head_sha"
  printf 'state=%s\n' "$obs_state"
  printf 'review_state=%s\n' "$obs_review_state"
  printf 'reviewed_sha=%s\n' "$obs_reviewed_sha"
  printf 'effort_observed=%s\n' "$obs_effort"
  exit "$status_rc"
fi

# subcmd == request
req_pr_raw=""
req_pr_rc=0
req_pr_raw="$(gh api "$first_target" --method GET 2>/dev/null)" || req_pr_rc=$?
[ "$req_pr_rc" -eq 0 ] || die_uncheckable "failed to read pull request #$pr"

req_pr_parsed=""
req_pr_val_rc=0
req_pr_parsed="$(validate_pr_payload "$req_pr_raw" "$pr" "$repo_arg")" || req_pr_val_rc=$?
[ "$req_pr_val_rc" -eq 0 ] && [ -n "$req_pr_parsed" ] || die_uncheckable "malformed or mismatched pull request payload"

NL='
'
resolved_repo="${req_pr_parsed%%"$NL"*}"
req_rest="${req_pr_parsed#*"$NL"}"
head_sha="${req_rest%%"$NL"*}"
unused_pending="${req_rest#*"$NL"}"
: "$unused_pending"

effort_out="default"
if [ "$seen_effort" -eq 1 ]; then
  effort_out="$effort"
fi
endpoint_path="/repos/$resolved_repo/pulls/$pr/copilot-code-review"

if [ "$execute" -eq 0 ]; then
  printf 'pr=%s\n' "$pr"
  printf 'head_sha=%s\n' "$head_sha"
  printf 'mode=preview\n'
  printf 'endpoint=POST %s\n' "$endpoint_path"
  printf 'effort_requested=%s\n' "$effort_out"
  exit 0
fi

post_args=("api" "repos/$resolved_repo/pulls/$pr/copilot-code-review" "--method" "POST" "--include")
if [ "$seen_effort" -eq 1 ]; then
  post_args[${#post_args[@]}]="-f"
  post_args[${#post_args[@]}]="review_effort=$effort"
fi

post_out=""
post_rc=0
post_out="$(gh "${post_args[@]}" 2>/dev/null)" || post_rc=$?
: "$post_rc"

status_line="$(printf '%s\n' "$post_out" | awk 'NR == 1 { sub(/\r$/, ""); print }')"
if [ "$(printf '%s\n' "$status_line" | grep -Ec '^HTTP/[0-9]+(\.[0-9]+)? [1-5][0-9][0-9]([[:space:]].*)?$' || true)" != "1" ]; then
  die_uncheckable "POST response missing parseable HTTP status line"
fi

http_status="$(printf '%s\n' "$status_line" | awk '{print $2}')"

case "$http_status" in
  201|409)
    printf 'pr=%s\n' "$pr"
    printf 'head_sha=%s\n' "$head_sha"
    printf 'mode=execute\n'
    printf 'endpoint=POST %s\n' "$endpoint_path"
    printf 'effort_requested=%s\n' "$effort_out"
    printf 'state=requested\n'
    printf 'http_status=%s\n' "$http_status"
    exit 0
    ;;
  1[0-9][0-9]|2[0-9][0-9])
    die_uncheckable "unexpected HTTP status from POST: $http_status"
    ;;
  *)
    body_text="$(printf '%s\n' "$post_out" | awk '
      found { print; next }
      { sub(/\r$/, ""); if ($0 == "") found = 1 }
    ')"
    reason="$(extract_unavailable_reason "$body_text")"
    printf 'pr=%s\n' "$pr"
    printf 'head_sha=%s\n' "$head_sha"
    printf 'mode=execute\n'
    printf 'endpoint=POST %s\n' "$endpoint_path"
    printf 'effort_requested=%s\n' "$effort_out"
    printf 'state=unavailable\n'
    printf 'http_status=%s\n' "$http_status"
    printf 'reason=%s\n' "$reason"
    exit 1
    ;;
esac
