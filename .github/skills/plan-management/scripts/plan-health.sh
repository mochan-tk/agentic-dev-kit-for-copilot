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
AWK_LEX_FILE="$WORK_DIR/lex.awk"

cat > "$AWK_LEX_FILE" <<'AWK'
BEGIN {
  RS = "\""
  for (i = 1; i <= 255; i++) {
    ord[sprintf("%c", i)] = i
  }
  in_str = 0
}

function check_utf8(str,    s, n, p, b1, b2, b3, b4) {
  s = str
  gsub(/[ -~]+/, " ", s)
  n = length(s)
  p = 1
  while (p <= n) {
    b1 = ord[substr(s, p, 1)]
    if (b1 >= 32 && b1 <= 127) {
      p++
    } else if (b1 >= 194 && b1 <= 223) {
      if (p + 1 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      if (b2 < 128 || b2 > 191) return 0
      p += 2
    } else if (b1 == 224) {
      if (p + 2 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      b3 = ord[substr(s, p + 2, 1)]
      if (b2 < 160 || b2 > 191 || b3 < 128 || b3 > 191) return 0
      p += 3
    } else if ((b1 >= 225 && b1 <= 236) || (b1 >= 238 && b1 <= 239)) {
      if (p + 2 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      b3 = ord[substr(s, p + 2, 1)]
      if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) return 0
      p += 3
    } else if (b1 == 237) {
      if (p + 2 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      b3 = ord[substr(s, p + 2, 1)]
      if (b2 < 128 || b2 > 159 || b3 < 128 || b3 > 191) return 0
      p += 3
    } else if (b1 == 240) {
      if (p + 3 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      b3 = ord[substr(s, p + 2, 1)]
      b4 = ord[substr(s, p + 3, 1)]
      if (b2 < 144 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) return 0
      p += 4
    } else if (b1 >= 241 && b1 <= 243) {
      if (p + 3 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      b3 = ord[substr(s, p + 2, 1)]
      b4 = ord[substr(s, p + 3, 1)]
      if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) return 0
      p += 4
    } else if (b1 == 244) {
      if (p + 3 > n) return 0
      b2 = ord[substr(s, p + 1, 1)]
      b3 = ord[substr(s, p + 2, 1)]
      b4 = ord[substr(s, p + 3, 1)]
      if (b2 < 128 || b2 > 143 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) return 0
      p += 4
    } else {
      return 0
    }
  }
  return 1
}

function lex_outside(str,    rem, out, tok) {
  rem = str
  out = ""
  while (length(rem) > 0) {
    if (match(rem, /^( |\t|\r|\n|[][{}:,])+/)) {
      out = out substr(rem, 1, RLENGTH)
      rem = substr(rem, RLENGTH + 1)
    } else if (match(rem, /^(true|false|null)/)) {
      tok = substr(rem, 1, RLENGTH)
      rem = substr(rem, RLENGTH + 1)
      if (rem != "" && rem !~ /^( |\t|\r|\n|[][{}:,])/) exit 10
      out = out tok
    } else if (match(rem, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) {
      tok = substr(rem, 1, RLENGTH)
      rem = substr(rem, RLENGTH + 1)
      if (rem != "" && rem !~ /^( |\t|\r|\n|[][{}:,])/) exit 10
      out = out "{\"" nk "\":\"" tok "\"}"
    } else {
      exit 10
    }
  }
  return out
}

{
  if (NR > 1) printf "\""
  if (!in_str) {
    printf "%s", lex_outside($0)
    in_str = 1
  } else {
    if (!check_utf8($0)) exit 11
    printf "%s", $0
    bs = 0
    pos = length($0)
    while (pos >= 1 && substr($0, pos, 1) == "\\") {
      bs++
      pos--
    }
    if (bs % 2 == 0) in_str = 0
  }
}
END {
  if (!in_str) exit 10
}
AWK

if [[ "$REPO_SET" -eq 1 ]]; then
  REPO_PATH="repos/$REPO"
else
  REPO_PATH='repos/{owner}/{repo}'
fi

# Sole executable gh call site: strictly REST GET.
api_get() {
  gh api "$@" --method GET
}

# jq variables ($a, $b, $m, $all, $orig, $line, $txt, etc.) stay literal for jq.
# shellcheck disable=SC2016
JQ_LIB='
  def is_json_object:
    type == "object" and (has($nk) | not);
  def num_lexeme:
    if type == "object" and length == 1 and has($nk) and (.[$nk] | type == "string")
    then .[$nk]
    else null
    end;
  def dec_trim:
    sub("\\A0+"; "") | if . == "" then "0" else . end;
  def dec_cmp($a; $b):
    if ($a | length) != ($b | length) then (($a | length) - ($b | length))
    elif $a == $b then 0
    elif $a < $b then -1
    else 1
    end;
  def dec_add($a; $b):
    ([$a | explode[] | . - 48] | reverse) as $da
    | ([$b | explode[] | . - 48] | reverse) as $db
    | ([($da | length), ($db | length)] | max) as $n
    | (reduce range(0; $n) as $i (
        {carry: 0, out: []};
        (($da[$i] // 0) + ($db[$i] // 0) + .carry) as $s
        | .carry = (if $s >= 10 then 1 else 0 end)
        | .out += [($s % 10) + 48]
      )) as $res
    | (if $res.carry > 0 then $res.out + [49] else $res.out end | reverse | implode | dec_trim);
  def dec_sub($a; $b):
    ([$a | explode[] | . - 48] | reverse) as $da
    | ([$b | explode[] | . - 48] | reverse) as $db
    | (reduce range(0; ($da | length)) as $i (
        {borrow: 0, out: []};
        (($da[$i] // 0) - ($db[$i] // 0) - .borrow) as $d
        | if $d < 0 then .borrow = 1 | .out += [$d + 10 + 48]
          else .borrow = 0 | .out += [$d + 48]
          end
      ))
    | (.out | reverse | implode | dec_trim);
  def norm_nonneg_int:
    num_lexeme
    | if . == null then null
      else
        (capture("\\A(?<neg>-?)(?<i>0|[1-9][0-9]*)(?:\\.(?<f>[0-9]+))?(?:[eE](?<es>[+-]?)(?<ed>[0-9]+))?\\z") // null) as $m
        | if $m == null then null
          else
            ($m.i + ($m.f // "")) as $all
            | if ($all | test("\\A0+\\z")) then ["0", "0"]
              elif $m.neg == "-" then null
              else
                ($all | sub("\\A0+"; "")) as $nz
                | ($nz | sub("0+\\z"; "")) as $sig
                | ((($nz | length) - ($sig | length)) | tostring) as $tz
                | ((($m.f // "") | length) | tostring) as $flen
                | (($m.ed // "0") | dec_trim) as $ed
                | if $m.es == "-" then
                    dec_add($flen; $ed) as $neg_shift
                    | if dec_cmp($tz; $neg_shift) >= 0 then [$sig, dec_sub($tz; $neg_shift)]
                      else null
                      end
                  else
                    dec_add($tz; $ed) as $pos_shift
                    | if dec_cmp($pos_shift; $flen) >= 0 then [$sig, dec_sub($pos_shift; $flen)]
                      else null
                      end
                  end
              end
          end
      end;
  def norm_pos_int:
    norm_nonneg_int | if . == null or .[0] == "0" then null else . end;
  def norm_from_uint:
    tostring
    | if . == "0" then ["0", "0"]
      else
        (. | sub("0+\\z"; "")) as $sig
        | [$sig, (((length - ($sig | length)) | tostring))]
      end;
  def pos_int_sort_key:
    norm_pos_int as $p
    | dec_add(($p[0] | length | tostring); $p[1]) as $dlen
    | [($dlen | length), $dlen, $p[0]];
  def repeat_zeros($z):
    if $z == "0" then ""
    else
      reduce ($z | explode[]) as $ch (
        "";
        (. + . + . + . + . + . + . + . + . + .) + (("0" * ($ch - 48)) // "")
      )
    end;
  def format_pos_int:
    norm_pos_int | .[0] + repeat_zeros(.[1]);
  def valid_pos_int:
    norm_pos_int != null;
  def valid_nonneg_int:
    norm_nonneg_int != null;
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
  local raw_file="$WORK_DIR/raw.json" lex_file="$WORK_DIR/lex.json"
  local rc=0 awk_rc=0
  : > "$raw_file"
  api_get "$endpoint" --paginate --slurp >"$raw_file" 2>/dev/null || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    rm -f "$raw_file"
    uncheckable "$label API read failed (exit $rc)"
  fi
  local raw_bytes non_nul_bytes
  raw_bytes=$(wc -c < "$raw_file" | tr -d '[:space:]')
  non_nul_bytes=$(LC_ALL=C tr -d '\000' < "$raw_file" | wc -c | tr -d '[:space:]')
  if [[ "$raw_bytes" -eq 0 || "$raw_bytes" -ne "$non_nul_bytes" ]]; then
    rm -f "$raw_file"
    uncheckable "$label response is empty or contains NUL bytes"
  fi
  if ! jq -se 'length == 1' "$raw_file" >/dev/null 2>&1; then
    rm -f "$raw_file"
    uncheckable "$label response is malformed JSON or not a single document"
  fi
  if ! jq -e '
    type == "array" and length > 0
    and all(.[]; type == "array" and length <= 100)
    and all(.[0:-1][]; length == 100)
  ' "$raw_file" >/dev/null 2>&1; then
    rm -f "$raw_file"
    uncheckable "$label response has invalid or incomplete page structure"
  fi
  # $ks and $c in the jq filter are jq-scoped bindings over decoded object keys.
  # shellcheck disable=SC2016
  CURRENT_NK=$(jq -r '
    ([.. | objects | keys_unsorted[]] | unique) as $ks
    | [range(0; ($ks | length) + 1) | "__ph_num_\(.)__" | select(. as $c | ($ks | index($c)) == null)][0]
  ' "$raw_file" 2>/dev/null) || {
    rm -f "$raw_file"
    uncheckable "$label numeric wrapper key selection failed"
  }
  if [[ -z "$CURRENT_NK" ]]; then
    rm -f "$raw_file"
    uncheckable "$label numeric wrapper key is empty"
  fi
  LC_ALL=C awk -v nk="$CURRENT_NK" -f "$AWK_LEX_FILE" "$raw_file" >"$lex_file" || awk_rc=$?
  rm -f "$raw_file"
  if [[ "$awk_rc" -eq 11 ]]; then
    rm -f "$lex_file"
    uncheckable "$label response contains invalid UTF-8 byte sequence"
  elif [[ "$awk_rc" -ne 0 ]]; then
    rm -f "$lex_file"
    uncheckable "$label response violates strict RFC 8259 JSON token syntax"
  fi
  MERGED_JSON=$(jq 'add' "$lex_file") || {
    rm -f "$lex_file"
    uncheckable "$label page merge failed"
  }
  rm -f "$lex_file"
  if ! printf '%s\n' "$MERGED_JSON" | jq -e --arg nk "$CURRENT_NK" "$JQ_LIB"'
    type == "array"
    and all(.[]; is_json_object and (.id | valid_pos_int))
    and ([.[].id | norm_pos_int] | length == (unique | length))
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
  and ([.[].number | norm_pos_int] | length == (unique | length))
' >/dev/null 2>&1; then
  uncheckable "open Epic item failed metadata, body, or sub_issues_summary validation"
fi

EPICS_JSON=$(printf '%s\n' "$CANDIDATE_ITEMS" | jq --arg nk "$EPICS_NK" "$JQ_LIB"'
  sort_by(.number | pos_int_sort_key)
')
OPEN_COUNT=$(printf '%s\n' "$EPICS_JSON" | jq 'length')

FLAGGED_COUNT=0
REPORT_LINES=""

for ((idx = 0; idx < OPEN_COUNT; idx++)); do
  epic_json=$(printf '%s\n' "$EPICS_JSON" | jq -c ".[$idx]")
  epic_num=$(printf '%s\n' "$epic_json" | jq -r --arg nk "$EPICS_NK" "$JQ_LIB"' .number | format_pos_int' 2>/dev/null) \
    || uncheckable "open Epic item number exceeds addressable length"
  epic_comments_norm=$(printf '%s\n' "$epic_json" | jq -c --arg nk "$EPICS_NK" "$JQ_LIB"' .comments | norm_nonneg_int')
  expected_total_norm=$(printf '%s\n' "$epic_json" | jq -c --arg nk "$EPICS_NK" "$JQ_LIB"'
    if (has("sub_issues_summary") and (.sub_issues_summary | is_json_object) and (.sub_issues_summary | has("total")))
    then (.sub_issues_summary.total | norm_nonneg_int)
    else null
    end
  ')

  fetch_merged_array "Epic #$epic_num sub-issues" "${REPO_PATH}/issues/${epic_num}/sub_issues?per_page=100"
  SUB_NK="$CURRENT_NK"
  SUB_JSON="$MERGED_JSON"
  sub_total=$(printf '%s\n' "$SUB_JSON" | jq 'length')
  sub_total_norm=$(printf '%s\n' "$sub_total" | jq -c --arg nk "$SUB_NK" "$JQ_LIB"' norm_from_uint')

  if [[ "$expected_total_norm" != "null" && "$sub_total_norm" != "$expected_total_norm" ]]; then
    uncheckable "Epic #$epic_num enumerated sub-issue count ($sub_total) does not match sub_issues_summary.total"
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
  comment_count_norm=$(printf '%s\n' "$comment_count" | jq -c --arg nk "$COMMENTS_NK" "$JQ_LIB"' norm_from_uint')

  if [[ "$comment_count_norm" != "$epic_comments_norm" ]]; then
    uncheckable "Epic #$epic_num enumerated comment count ($comment_count) does not match Epic comments count"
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
            | (.number | format_pos_int) as $snum
            | (if ($sub_repo | ascii_downcase) == $epic_repo then "#\($snum)" else "\($sub_repo)#\($snum)" end) as $ref
            | "  review - sub-issue \($ref) state_reason: \($sr)"
          )
        ]
      | join("\n")
    ' 2>/dev/null) \
    || uncheckable "Epic #$epic_num sub-issue number exceeds addressable length"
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
