#!/usr/bin/env bash
# test-copilot-review.sh -- offline regression suite for copilot-review.sh.
#
# Three-layer offline wall:
#   1. A strict PATH-first gh shim under mktemp -d verified before case 1.
#   2. A forbidden-call log asserted empty after every case plus exact
#      allowed-call-sequence assertions per case.
#   3. Reserved .invalid GH_HOST, non-credential placeholder tokens, empty
#      GH_CONFIG_DIR, and synthetic fixtures for a fictional repository.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
# shellcheck source=/dev/null
. "$HERE/lib.sh"

HELPER="$ROOT/.github/scripts/copilot-review.sh"
TEST_BASH="$(command -v "${BASH:-bash}")"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/copilot-review-test.XXXXXX")" || exit 1
if [ -z "$WORK" ] || [ ! -d "$WORK" ]; then
  echo "FATAL: failed to create temporary working directory" >&2
  exit 1
fi
trap 'chmod 700 "$WORK/ro-tmp" 2>/dev/null || true; rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/empty-gh-config" "$WORK/case" "$WORK/ro-tmp"
chmod 500 "$WORK/ro-tmp"

export GH_HOST="copilot-review-offline.invalid"
export GH_TOKEN="offline-placeholder-not-a-token"
export GITHUB_TOKEN="offline-placeholder-not-a-token"
export GH_CONFIG_DIR="$WORK/empty-gh-config"
export GH_CALLS_LOG="$WORK/gh-calls.log"
export GH_FORBIDDEN_LOG="$WORK/gh-forbidden.log"
export CASE_DIR="$WORK/case"

cat > "$WORK/bin/gh" <<'SHIM'
#!/usr/bin/env bash
set -u

line=""
for arg in "$@"; do
  if [ -z "$line" ]; then
    line="$arg"
  else
    line="$line $arg"
  fi
done
printf '%s\n' "$line" >> "$GH_CALLS_LOG"

refuse() {
  printf '%s\n' "$line" >> "$GH_FORBIDDEN_LOG"
  echo "gh shim refused call: $line" >&2
  exit 64
}

[ "$#" -ge 1 ] || refuse
[ "$1" = "api" ] || refuse

# Allowed form 1: PR read GET
if [ "$#" -eq 4 ] && [ "$3" = "--method" ] && [ "$4" = "GET" ]; then
  case "$2" in
    repos/acme-fictional/widget-kit/pulls/9|\
    repos/Acme-Fictional/Widget-Kit/pulls/9|\
    repos/'{owner}/{repo}'/pulls/9|\
    repos/other-fictional/wrong-repo/pulls/9)
      count=0
      if [ -f "$CASE_DIR/pr.count" ]; then
        count="$(cat "$CASE_DIR/pr.count")"
      fi
      count=$((count + 1))
      printf '%s\n' "$count" > "$CASE_DIR/pr.count"
      if [ "$count" -eq 1 ]; then
        [ ! -f "$CASE_DIR/pr1.fail" ] || { echo "simulated pr1 failure" >&2; exit 1; }
        [ -f "$CASE_DIR/pr1.raw" ] || refuse
        cat "$CASE_DIR/pr1.raw"
        exit 0
      elif [ "$count" -eq 2 ]; then
        [ ! -f "$CASE_DIR/pr2.fail" ] || { echo "simulated pr2 failure" >&2; exit 1; }
        [ -f "$CASE_DIR/pr2.raw" ] || refuse
        cat "$CASE_DIR/pr2.raw"
        exit 0
      else
        refuse
      fi
      ;;
  esac
fi

# Allowed form 2: Paginated reviews GET (never --jq or --template)
if [ "$#" -eq 6 ] \
  && [ "$2" = "repos/acme-fictional/widget-kit/pulls/9/reviews?per_page=100" ] \
  && [ "$3" = "--paginate" ] \
  && [ "$4" = "--slurp" ] \
  && [ "$5" = "--method" ] \
  && [ "$6" = "GET" ]; then
  rcount=0
  if [ -f "$CASE_DIR/rev.count" ]; then
    rcount="$(cat "$CASE_DIR/rev.count")"
  fi
  rcount=$((rcount + 1))
  printf '%s\n' "$rcount" > "$CASE_DIR/rev.count"
  [ "$rcount" -eq 1 ] || refuse
  if [ -f "$CASE_DIR/reviews.raw" ]; then
    cat "$CASE_DIR/reviews.raw"
  fi
  if [ -f "$CASE_DIR/reviews.fail" ]; then
    echo "simulated paginated reviews failure" >&2
    exit 1
  fi
  [ -f "$CASE_DIR/reviews.raw" ] || refuse
  exit 0
fi

# Allowed form 3 & 4: POST copilot-code-review (--include, optional -f review_effort=...)
if [ "$#" -eq 5 ] \
  && [ "$2" = "repos/acme-fictional/widget-kit/pulls/9/copilot-code-review" ] \
  && [ "$3" = "--method" ] \
  && [ "$4" = "POST" ] \
  && [ "$5" = "--include" ]; then
  post_ok=1
elif [ "$#" -eq 7 ] \
  && [ "$2" = "repos/acme-fictional/widget-kit/pulls/9/copilot-code-review" ] \
  && [ "$3" = "--method" ] \
  && [ "$4" = "POST" ] \
  && [ "$5" = "--include" ] \
  && [ "$6" = "-f" ]; then
  case "$7" in
    review_effort=lite|review_effort=balanced|review_effort=max|review_effort=adaptive)
      post_ok=1
      ;;
    *)
      post_ok=0
      ;;
  esac
else
  post_ok=0
fi

if [ "$post_ok" -eq 1 ]; then
  pcount=0
  if [ -f "$CASE_DIR/post.count" ]; then
    pcount="$(cat "$CASE_DIR/post.count")"
  fi
  pcount=$((pcount + 1))
  printf '%s\n' "$pcount" > "$CASE_DIR/post.count"
  [ "$pcount" -eq 1 ] || refuse
  [ -f "$CASE_DIR/post.http" ] || refuse
  cat "$CASE_DIR/post.http"
  post_rc=0
  if [ -f "$CASE_DIR/post.rc" ]; then
    post_rc="$(cat "$CASE_DIR/post.rc")"
  fi
  exit "$post_rc"
fi

refuse
SHIM
chmod +x "$WORK/bin/gh"
PATH="$WORK/bin:$PATH"
export PATH

if [ "$(command -v gh)" != "$WORK/bin/gh" ]; then
  echo "FATAL: PATH-first gh shim check failed: $(command -v gh)" >&2
  exit 1
fi

# Restricted PATH directories for missing-dependency tests (zero network).
mkdir -p "$WORK/bin-no-gh" "$WORK/bin-no-jq"
ln -s "$(command -v jq)" "$WORK/bin-no-gh/jq"
ln -s "$WORK/bin/gh" "$WORK/bin-no-jq/gh"

FIX_REPO="acme-fictional/widget-kit"
HEAD_SHA="1111111111111111111111111111111111111111"
OLD_SHA="2222222222222222222222222222222222222222"
OLDER_SHA="3333333333333333333333333333333333333333"
RACE_SHA="4444444444444444444444444444444444444444"
COPILOT_LOGIN="copilot-pull-request-reviewer[bot]"
COPILOT_ID=175728472

reset_case() {
  rm -rf "$CASE_DIR"
  mkdir -p "$CASE_DIR"
  : > "$GH_CALLS_LOG"
  : > "$GH_FORBIDDEN_LOG"
}

# set_pr <slot:1|2|both> <number> <repo> <head_sha> <pr_state> <req_reviewers_json>
set_pr() {
  local slot="$1" num="$2" repo="$3" sha="$4" pr_state="$5" req_json="$6"
  local doc
  doc="$(jq -n \
    --argjson number "$num" \
    --arg repo "$repo" \
    --arg sha "$sha" \
    --arg state "$pr_state" \
    --argjson req "$req_json" \
    '{
      number: $number,
      state: $state,
      head: { sha: $sha },
      base: { repo: { full_name: $repo } },
      requested_reviewers: $req
    }')"
  case "$slot" in
    1) printf '%s\n' "$doc" > "$CASE_DIR/pr1.raw" ;;
    2) printf '%s\n' "$doc" > "$CASE_DIR/pr2.raw" ;;
    both)
      printf '%s\n' "$doc" > "$CASE_DIR/pr1.raw"
      printf '%s\n' "$doc" > "$CASE_DIR/pr2.raw"
      ;;
  esac
}

# review_json <id> <login> <user_id> <flag:true|false|null|absent> <state> <commit_id> <submitted_at> <effort:absent|null|<str>>
review_json() {
  local id="$1" login="$2" uid="$3" flag="$4" rstate="$5" csha="$6" sub="$7" eff="$8"
  jq -n \
    --argjson id "$id" \
    --arg login "$login" \
    --argjson uid "$uid" \
    --arg flag "$flag" \
    --arg rstate "$rstate" \
    --arg csha "$csha" \
    --arg sub "$sub" \
    --arg eff "$eff" \
    '{
      id: $id,
      user: { login: $login, id: $uid },
      state: $rstate,
      commit_id: $csha,
      submitted_at: $sub,
      body: "synthetic review prose that must never be printed"
    }
    | if $flag == "true" then . + { is_copilot_code_review: true }
      elif $flag == "false" then . + { is_copilot_code_review: false }
      elif $flag == "null" then . + { is_copilot_code_review: null }
      else . end
    | if $eff == "absent" then .
      elif $eff == "null" then . + { copilot_code_review_effort: null }
      else . + { copilot_code_review_effort: $eff } end'
}

awk 'BEGIN {
  chunk = sprintf("%1024s", "");
  gsub(/ /, "a", chunk);
  for (i = 0; i < 1024; i++) printf "%s", chunk;
}' > "$WORK/pad-1mib.txt"

set_post() {
  local rc="$1" status_line="$2" body_text="$3"
  printf '%s\n' "$rc" > "$CASE_DIR/post.rc"
  printf '%s\r\nContent-Type: application/json; charset=utf-8\r\n\r\n%s\n' \
    "$status_line" "$body_text" > "$CASE_DIR/post.http"
}

set_large_post() {
  local rc="$1" status_line="$2" prefix_json="$3"
  printf '%s\n' "$rc" > "$CASE_DIR/post.rc"
  {
    printf '%s\r\nContent-Type: application/json; charset=utf-8\r\n\r\n%s,"pad":"' \
      "$status_line" "$prefix_json"
    cat "$WORK/pad-1mib.txt"
    printf '"}\n'
  } > "$CASE_DIR/post.http"
}

# assert_case <name> <want_rc> <want_stdout> <want_calls> <custom_path_or_-> <direct_or_bash> [helper args...]
assert_case() {
  local name="$1" want_rc="$2" want_stdout="$3" want_calls="$4" custom_path="$5" mode="$6"
  shift 6

  local out_file="$WORK/stdout.cap" err_file="$WORK/stderr.cap"
  : > "$out_file"
  : > "$err_file"

  local rc=0
  if [ "$custom_path" != "-" ]; then
    if [ "$mode" = "direct" ]; then
      PATH="$custom_path" "$HELPER" "$@" >"$out_file" 2>"$err_file" || rc=$?
    else
      PATH="$custom_path" "$TEST_BASH" "$HELPER" "$@" >"$out_file" 2>"$err_file" || rc=$?
    fi
  else
    if [ "$mode" = "direct" ]; then
      "$HELPER" "$@" >"$out_file" 2>"$err_file" || rc=$?
    else
      "$TEST_BASH" "$HELPER" "$@" >"$out_file" 2>"$err_file" || rc=$?
    fi
  fi

  local got_stdout got_stderr got_calls got_forbidden fail_reasons=""
  got_stdout="$(cat "$out_file")"
  got_stderr="$(cat "$err_file")"
  got_calls="$(cat "$GH_CALLS_LOG")"
  got_forbidden="$(cat "$GH_FORBIDDEN_LOG")"

  if [ "$rc" -ne "$want_rc" ]; then
    fail_reasons="${fail_reasons}rc=$rc (want $want_rc); "
  fi

  if [ -n "$got_forbidden" ]; then
    fail_reasons="${fail_reasons}forbidden gh call(s) logged; "
  fi

  if [ "$want_stdout" = "__NONEMPTY_HELP__" ]; then
    if [ -z "$got_stdout" ] || ! printf '%s\n' "$got_stdout" | grep -q "copilot-review.sh"; then
      fail_reasons="${fail_reasons}help stdout missing usage text; "
    fi
  else
    if [ "$got_stdout" != "$want_stdout" ]; then
      fail_reasons="${fail_reasons}stdout mismatch; "
    fi
  fi

  if [ "$want_rc" -eq 2 ] || [ "$want_rc" -eq 3 ]; then
    if [ -n "$got_stdout" ]; then
      fail_reasons="${fail_reasons}stdout not empty on exit $want_rc; "
    fi
    if [ -z "$got_stderr" ]; then
      fail_reasons="${fail_reasons}stderr empty on exit $want_rc; "
    fi
  else
    if [ -n "$got_stderr" ]; then
      fail_reasons="${fail_reasons}unexpected stderr on exit $want_rc; "
    fi
  fi

  if [ "$got_calls" != "$want_calls" ]; then
    fail_reasons="${fail_reasons}gh call sequence mismatch; "
  fi

  if [ -z "$fail_reasons" ]; then
    t_ok "$name"
  else
    t_fail "$name ($fail_reasons)"
    [ -z "$got_stdout" ] || printf 'stdout:\n%s\n' "$got_stdout" | sed 's/^/    # /'
    [ -z "$got_stderr" ] || printf 'stderr:\n%s\n' "$got_stderr" | sed 's/^/    # /'
    [ -z "$got_calls" ] || printf 'gh_calls:\n%s\n' "$got_calls" | sed 's/^/    # /'
    [ -z "$got_forbidden" ] || printf 'forbidden:\n%s\n' "$got_forbidden" | sed 's/^/    # /'
  fi
}

THREE_GETS="api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET
api repos/$FIX_REPO/pulls/9 --method GET"

TWO_GETS="api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET"

ONE_GET="api repos/$FIX_REPO/pulls/9 --method GET"

# ==========================================================================
# 1. status states & reference-review selection
# ==========================================================================

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "closed" '[]'
r1="$(review_json 501 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r1" > "$CASE_DIR/reviews.raw"
assert_case "status: completed on closed PR (COMMENTED, balanced)" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=balanced" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_early="$(review_json 900 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T09:00:00Z" "lite")"
r_late="$(review_json 500 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T11:30:00Z" "max")"
printf '[[%s,%s]]\n' "$r_early" "$r_late" > "$CASE_DIR/reviews.raw"
assert_case "status: completed picks latest head review by submitted_at" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=max" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_low_id="$(review_json 101 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T12:00:00Z" "lite")"
r_high_id="$(review_json 205 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T12:00:00Z" "adaptive")"
printf '[[%s,%s]]\n' "$r_high_id" "$r_low_id" > "$CASE_DIR/reviews.raw"
assert_case "status: completed breaks submitted_at tie by highest id" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=adaptive" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_app="$(review_json 601 "$COPILOT_LOGIN" "$COPILOT_ID" true "APPROVED" "$HEAD_SHA" "2026-11-28T13:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_app" > "$CASE_DIR/reviews.raw"
assert_case "status: completed preserves APPROVED review_state verbatim" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=APPROVED
reviewed_sha=$HEAD_SHA
effort_observed=balanced" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{"login":"copilot-pull-request-reviewer[bot]","id":175728472}]'
r_done="$(review_json 602 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T13:05:00Z" "balanced")"
printf '[[%s]]\n' "$r_done" > "$CASE_DIR/reviews.raw"
assert_case "status: completed wins over pending re-request on same head" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=balanced" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{"login":"copilot-pull-request-reviewer[bot]"}]'
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "status: requested by login with no prior review" 1 \
"pr=9
head_sha=$HEAD_SHA
state=requested
review_state=-
reviewed_sha=-
effort_observed=unobserved" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{"id":175728472}]'
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "status: requested by id 175728472 alone" 1 \
"pr=9
head_sha=$HEAD_SHA
state=requested
review_state=-
reviewed_sha=-
effort_observed=unobserved" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{"login":"copilot-pull-request-reviewer[bot]","id":175728472}]'
r_older="$(review_json 301 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$OLDER_SHA" "2026-11-27T08:00:00Z" "balanced")"
r_old="$(review_json 302 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$OLD_SHA" "2026-11-28T08:00:00Z" "lite")"
printf '[[%s,%s]]\n' "$r_older" "$r_old" > "$CASE_DIR/reviews.raw"
assert_case "status: requested re-request over older Copilot review reports older reviewed_sha" 1 \
"pr=9
head_sha=$HEAD_SHA
state=requested
review_state=COMMENTED
reviewed_sha=$OLD_SHA
effort_observed=lite" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_older="$(review_json 401 "$COPILOT_LOGIN" "$COPILOT_ID" true "APPROVED" "$OLDER_SHA" "2026-11-27T08:00:00Z" "lite")"
r_old="$(review_json 402 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$OLD_SHA" "2026-11-28T08:00:00Z" "balanced")"
printf '[[%s,%s]]\n' "$r_older" "$r_old" > "$CASE_DIR/reviews.raw"
assert_case "status: stale when counted reviews exist only for older commits" 1 \
"pr=9
head_sha=$HEAD_SHA
state=stale
review_state=COMMENTED
reviewed_sha=$OLD_SHA
effort_observed=balanced" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "status: not-requested when neither review nor pending request exists" 1 \
"pr=9
head_sha=$HEAD_SHA
state=not-requested
review_state=-
reviewed_sha=-
effort_observed=unobserved" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_no_eff="$(review_json 701 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T14:00:00Z" "absent")"
printf '[[%s]]\n' "$r_no_eff" > "$CASE_DIR/reviews.raw"
assert_case "status: effort_observed=unobserved when effort field is absent" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=unobserved" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_null_eff="$(review_json 702 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T14:05:00Z" "null")"
printf '[[%s]]\n' "$r_null_eff" > "$CASE_DIR/reviews.raw"
assert_case "status: effort_observed=unobserved when effort field is null" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=unobserved" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

# ==========================================================================
# 2. Provider exclusion (Codex & human reviews)
# ==========================================================================

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{"login":"octocat","id":999}]'
r_codex="$(review_json 801 "chatgpt-codex-connector[bot]" 55555 false "COMMENTED" "$HEAD_SHA" "2026-11-28T15:00:00Z" "absent")"
r_human="$(review_json 802 "octocat" 999 absent "APPROVED" "$HEAD_SHA" "2026-11-28T15:01:00Z" "absent")"
printf '[[%s,%s]]\n' "$r_codex" "$r_human" > "$CASE_DIR/reviews.raw"
assert_case "provider exclusion: Codex and human APPROVED head reviews give not-requested" 1 \
"pr=9
head_sha=$HEAD_SHA
state=not-requested
review_state=-
reviewed_sha=-
effort_observed=unobserved" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_old_cp="$(review_json 810 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$OLD_SHA" "2026-11-27T12:00:00Z" "balanced")"
r_codex2="$(review_json 811 "chatgpt-codex-connector[bot]" 55555 null "COMMENTED" "$HEAD_SHA" "2026-11-28T15:10:00Z" "absent")"
r_human2="$(review_json 812 "reviewer-human" 777 false "APPROVED" "$HEAD_SHA" "2026-11-28T15:12:00Z" "absent")"
printf '[[%s,%s,%s]]\n' "$r_old_cp" "$r_codex2" "$r_human2" > "$CASE_DIR/reviews.raw"
assert_case "provider exclusion: Codex and human head reviews beside older Copilot review stay stale" 1 \
"pr=9
head_sha=$HEAD_SHA
state=stale
review_state=COMMENTED
reviewed_sha=$OLD_SHA
effort_observed=balanced" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

# ==========================================================================
# 3. Pagination (>100 reviews across pages with --paginate --slurp)
# ==========================================================================

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
jq -n \
  --arg head "$HEAD_SHA" \
  --arg cp_login "$COPILOT_LOGIN" \
  --argjson cp_id "$COPILOT_ID" \
  '[
    [ range(1; 101) | {
        id: .,
        user: { login: ("human-" + tostring), id: (1000 + .) },
        state: "COMMENTED",
        commit_id: $head,
        submitted_at: "2026-11-28T10:00:00Z"
      }
    ],
    [
      {
        id: 101,
        user: { login: $cp_login, id: $cp_id },
        is_copilot_code_review: true,
        state: "COMMENTED",
        commit_id: $head,
        submitted_at: "2026-11-28T16:00:00Z",
        copilot_code_review_effort: "max"
      }
    ]
  ]' > "$CASE_DIR/reviews.raw"
assert_case "pagination: 100 non-Copilot reviews on page 1 + counted head review on page 2 -> completed" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=max" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

# ==========================================================================
# 4. Uncheckable cases (exit 3, empty stdout)
# ==========================================================================

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_pr 2 9 "$FIX_REPO" "$RACE_SHA" "open" '[]'
r_ok="$(review_json 901 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_ok" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: head.sha race between first and final PR reads exits 3" 3 "" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_pr 2 10 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: final PR read naming another PR number exits 3" 3 "" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_pr 2 9 "other-fictional/widget-kit" "$HEAD_SHA" "open" '[]'
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: final PR read naming another repository exits 3" 3 "" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_dis1="$(review_json 910 "octocat" 999 true "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_dis1" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: identity disagreement (flag true with non-Copilot login) exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_dis2="$(review_json 911 "$COPILOT_LOGIN" "$COPILOT_ID" false "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_dis2" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: identity disagreement (Copilot login with flag false) exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_dis3="$(review_json 912 "$COPILOT_LOGIN" "$COPILOT_ID" absent "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_dis3" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: identity disagreement (Copilot login with flag absent) exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
: > "$CASE_DIR/pr1.fail"
assert_case "uncheckable: unreadable first PR read exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
: > "$CASE_DIR/pr2.fail"
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: unreadable final PR read exits 3" 3 "" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
printf '<html>502 Bad Gateway</html>\n' > "$CASE_DIR/pr1.raw"
assert_case "uncheckable: non-JSON PR read exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
printf '[]\n' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: outer [] for slurped reviews exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
printf '[[{}]]\n' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: malformed review entry {} exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_dup="$(review_json 920 "octocat" 999 false "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "absent")"
printf '[[%s],[%s]]\n' "$r_dup" "$r_dup" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: duplicate review id across pages exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
jq -n --arg repo "$FIX_REPO" --arg sha "$HEAD_SHA" \
  '{number: 9, head: {sha: $sha}, base: {repo: {full_name: $repo}}}' > "$CASE_DIR/pr1.raw"
assert_case "uncheckable: missing requested_reviewers exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{}]'
assert_case "uncheckable: requested_reviewers of [{}] exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "not-a-40-hex-sha" "open" '[]'
assert_case "uncheckable: malformed head.sha exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_bad_csha="$(review_json 930 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "shortsha" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_bad_csha" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review with malformed commit_id exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_bad_ts="$(review_json 931 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00+09:00" "balanced")"
printf '[[%s]]\n' "$r_bad_ts" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review with non-UTC submitted_at exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_bad_st="$(review_json 932 "$COPILOT_LOGIN" "$COPILOT_ID" true "commented" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_bad_st" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review with non-uppercase state token exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_bad_eff="$(review_json 933 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "bad effort!")"
printf '[[%s]]\n' "$r_bad_eff" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review with invalid effort token exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_page1="$(review_json 940 "octocat" 999 false "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "absent")"
printf '[[%s]]\n' "$r_page1" > "$CASE_DIR/reviews.raw"
: > "$CASE_DIR/reviews.fail"
assert_case "uncheckable: paginated reviews read failing after printing page 1 exits 3" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET" \
"-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
assert_case "uncheckable: -R mismatch against base.repo.full_name exits 3" 3 "" \
"api repos/other-fictional/wrong-repo/pulls/9 --method GET" \
"-" "bash" status --pr 9 -R "other-fictional/wrong-repo"

# ==========================================================================
# 5. Usage & --help (exit 2 with zero gh calls; --help exit 0 with zero gh)
# ==========================================================================

reset_case
assert_case "usage: --help prints usage on stdout with exit 0 and zero gh calls" 0 \
"__NONEMPTY_HELP__" "" "-" "bash" --help

reset_case
assert_case "usage: executable --help via shebang exits 0 with zero gh calls" 0 \
"__NONEMPTY_HELP__" "" "-" "direct" --help

reset_case
assert_case "usage: missing subcommand exits 2" 2 "" "" "-" "bash"

reset_case
assert_case "usage: unknown subcommand exits 2" 2 "" "" "-" "bash" inspect --pr 9

reset_case
assert_case "usage: missing --pr exits 2" 2 "" "" "-" "bash" status -R "$FIX_REPO"

reset_case
assert_case "usage: non-numeric --pr exits 2" 2 "" "" "-" "bash" status --pr nine -R "$FIX_REPO"

reset_case
assert_case "usage: zero --pr exits 2" 2 "" "" "-" "bash" status --pr 0 -R "$FIX_REPO"

reset_case
assert_case "usage: malformed -R exits 2" 2 "" "" "-" "bash" status --pr 9 -R "not-owner-slash-repo"

reset_case
assert_case "usage: unknown option exits 2" 2 "" "" "-" "bash" status --pr 9 --bogus

reset_case
assert_case "usage: duplicate --pr option exits 2" 2 "" "" "-" "bash" status --pr 9 --pr 9

reset_case
assert_case "usage: duplicate -R option exits 2" 2 "" "" "-" "bash" status --pr 9 -R "$FIX_REPO" -R "$FIX_REPO"

reset_case
assert_case "usage: duplicate --effort option exits 2" 2 "" "" "-" "bash" request --pr 9 --effort lite --effort max

reset_case
assert_case "usage: duplicate --execute option exits 2" 2 "" "" "-" "bash" request --pr 9 --execute --execute

reset_case
assert_case "usage: --effort on status exits 2" 2 "" "" "-" "bash" status --pr 9 --effort balanced

reset_case
assert_case "usage: --execute on status exits 2" 2 "" "" "-" "bash" status --pr 9 --execute

reset_case
assert_case "usage: invalid --effort on request exits 2" 2 "" "" "-" "bash" request --pr 9 --effort turbo

reset_case
assert_case "usage: PATH without gh exits 2 with zero gh calls" 2 "" "" "$WORK/bin-no-gh" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
assert_case "usage: PATH without jq exits 2 with zero gh calls" 2 "" "" "$WORK/bin-no-jq" "bash" status --pr 9 -R "$FIX_REPO"

# ==========================================================================
# 6. Repository resolution (without -R & case-insensitive -R)
# ==========================================================================

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_res="$(review_json 1001 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T17:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_res" > "$CASE_DIR/reviews.raw"
assert_case "repo resolution: status without -R uses placeholders first then base.repo.full_name" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=balanced" \
"api repos/{owner}/{repo}/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET
api repos/$FIX_REPO/pulls/9 --method GET" \
"-" "bash" status --pr 9

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_case="$(review_json 1002 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T17:05:00Z" "lite")"
printf '[[%s]]\n' "$r_case" > "$CASE_DIR/reviews.raw"
assert_case "repo resolution: case-insensitive -R match uses base.repo.full_name afterwards" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=lite" \
"api repos/Acme-Fictional/Widget-Kit/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/reviews?per_page=100 --paginate --slurp --method GET
api repos/$FIX_REPO/pulls/9 --method GET" \
"-" "bash" status --pr 9 -R "Acme-Fictional/Widget-Kit"

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
assert_case "repo resolution: request preview without -R resolves endpoint from base.repo.full_name" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=preview
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default" \
"api repos/{owner}/{repo}/pulls/9 --method GET" \
"-" "bash" request --pr 9

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 0 "HTTP/2.0 201 Created" '{"state":"PENDING"}'
assert_case "repo resolution: request --execute without -R targets base.repo.full_name on POST" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=requested
http_status=201" \
"api repos/{owner}/{repo}/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 --execute

# ==========================================================================
# 7. GET-only proof (request preview default and all --effort values)
# ==========================================================================

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
assert_case "preview GET-only: default effort makes 1 GET and 0 POST" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=preview
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default" \
"$ONE_GET" "-" "bash" request --pr 9 -R "$FIX_REPO"

for eff in lite balanced max adaptive; do
  reset_case
  set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
  assert_case "preview GET-only: --effort $eff makes 1 GET and 0 POST" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=preview
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=$eff" \
"$ONE_GET" "-" "bash" request --pr 9 -R "$FIX_REPO" --effort "$eff"
done

# ==========================================================================
# 8. request --execute (201, 409, 422, 403, 429, 503, exit 3 failure modes)
# ==========================================================================

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 0 "HTTP/2.0 201 Created" '{"state":"PENDING"}'
assert_case "execute: HTTP 201 without --effort omits review_effort and emits state=requested" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=requested
http_status=201" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 0 "HTTP/2.0 201 Created" '{"state":"PENDING"}'
assert_case "execute: HTTP 201 with --effort max sends review_effort=max" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=max
state=requested
http_status=201" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include -f review_effort=max" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --effort max --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 1 "HTTP/2.0 409 Conflict" '{"message":"Copilot code review is already pending"}'
assert_case "execute: HTTP 409 already pending emits state=requested, http_status=409, exit 0" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=balanced
state=requested
http_status=409" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include -f review_effort=balanced" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --effort balanced --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 1 "HTTP/2.0 422 Unprocessable Entity" '{"message":"Validation Failed","failure_reason":"INVALID_REVIEW_EFFORT"}'
assert_case "execute: HTTP 422 with failure_reason emits unavailable and failure_reason" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=adaptive
state=unavailable
http_status=422
reason=INVALID_REVIEW_EFFORT" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include -f review_effort=adaptive" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --effort adaptive --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 1 "HTTP/2.0 422 Unprocessable Entity" '{"message":"No Copilot quota remaining\ncontact admin"}'
assert_case "execute: HTTP 422 with message only emits sanitized single-line message" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=unavailable
http_status=422
reason=No Copilot quota remaining contact admin" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 1 "HTTP/2.0 403 Forbidden" '{"message":"Forbidden","failure_reason":"ACTOR_FLAGGED"}'
assert_case "execute: HTTP 403 ACTOR_FLAGGED emits unavailable with reason=ACTOR_FLAGGED" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=lite
state=unavailable
http_status=403
reason=ACTOR_FLAGGED" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include -f review_effort=lite" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --effort lite --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 1 "HTTP/2.0 429 Too Many Requests" '{"message":"Too Many Requests","failure_reason":"RATE_LIMITED"}'
assert_case "execute: HTTP 429 RATE_LIMITED emits unavailable with reason=RATE_LIMITED" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=unavailable
http_status=429
reason=RATE_LIMITED" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 1 "HTTP/2.0 503 Service Unavailable" '<html>Service Unavailable</html>'
assert_case "execute: HTTP 503 non-JSON body emits unavailable with reason=-" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=unavailable
http_status=503
reason=-" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
printf '1\n' > "$CASE_DIR/post.rc"
printf 'malformed transport failure without http header\n' > "$CASE_DIR/post.http"
assert_case "execute: unparseable POST status line exits 3 with 1 POST and no retry" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 0 "HTTP/2.0 200 OK" '{"unexpected":"ok"}'
assert_case "execute: undocumented HTTP 200 exits 3 with 1 POST and no retry" 3 "" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
LONG_250="$(printf '%250s' '' | tr ' ' 'x')"
LONG_200="$(printf '%200s' '' | tr ' ' 'x')"
set_post 1 "HTTP/2.0 422 Unprocessable Entity" "{\"failure_reason\":\"$LONG_250\"}"
assert_case "execute: HTTP 422 truncates reason to 200 printable ASCII chars" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=unavailable
http_status=422
reason=$LONG_200" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
: > "$CASE_DIR/pr1.fail"
assert_case "execute: unreadable PR read exits 3 with zero POST calls" 3 "" \
"$ONE_GET" "-" "bash" request --pr 9 -R "$FIX_REPO" --execute

# ==========================================================================
# 9. Strict string-anchor, calendar-date, sub-nanosecond, & request PR schema
# ==========================================================================

reset_case
jq -n --arg repo "$FIX_REPO" --arg sha "$HEAD_SHA" \
  '{number: 9, head: {sha: ($sha + "\n")}, base: {repo: {full_name: $repo}}, requested_reviewers: []}' > "$CASE_DIR/pr1.raw"
assert_case "uncheckable: head.sha with trailing newline exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
jq -n --arg repo "$FIX_REPO" --arg sha "$HEAD_SHA" \
  '{number: 9, head: {sha: $sha}, base: {repo: {full_name: ($repo + "\n")}}, requested_reviewers: []}' > "$CASE_DIR/pr1.raw"
assert_case "uncheckable: base.repo.full_name with trailing newline exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
jq -n --arg login "$COPILOT_LOGIN" --argjson uid "$COPILOT_ID" --arg sha "$HEAD_SHA" \
  '[[{id: 950, user: {login: $login, id: $uid}, is_copilot_code_review: true, state: "COMMENTED\n", commit_id: $sha, submitted_at: "2026-11-28T10:00:00Z", copilot_code_review_effort: "balanced"}]]' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review state with trailing newline exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
jq -n --arg login "$COPILOT_LOGIN" --argjson uid "$COPILOT_ID" --arg sha "$HEAD_SHA" \
  '[[{id: 951, user: {login: $login, id: $uid}, is_copilot_code_review: true, state: "COMMENTED", commit_id: ($sha + "\n"), submitted_at: "2026-11-28T10:00:00Z", copilot_code_review_effort: "balanced"}]]' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review commit_id with trailing newline exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
jq -n --arg login "$COPILOT_LOGIN" --argjson uid "$COPILOT_ID" --arg sha "$HEAD_SHA" \
  '[[{id: 952, user: {login: $login, id: $uid}, is_copilot_code_review: true, state: "COMMENTED", commit_id: $sha, submitted_at: "2026-11-28T10:00:00Z", copilot_code_review_effort: "balanced\n"}]]' > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: counted review effort with trailing newline exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_feb31="$(review_json 960 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-02-31T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_feb31" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: impossible calendar date (2026-02-31) in submitted_at exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_feb29="$(review_json 961 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-02-29T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_feb29" > "$CASE_DIR/reviews.raw"
assert_case "uncheckable: non-leap 2026-02-29 in submitted_at exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
r_sub1="$(review_json 900 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T12:00:00.1234567891Z" "lite")"
r_sub2="$(review_json 100 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T12:00:00.1234567892Z" "max")"
printf '[[%s,%s]]\n' "$r_sub1" "$r_sub2" > "$CASE_DIR/reviews.raw"
assert_case "status: completed preserves >9-digit fractional-second ordering on submitted_at" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=max" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
jq -n --arg repo "$FIX_REPO" --arg sha "$HEAD_SHA" \
  '{number: 9, head: {sha: $sha}, base: {repo: {full_name: $repo}}}' > "$CASE_DIR/pr1.raw"
set_post 0 "HTTP/2.0 201 Created" '{"state":"PENDING"}'
assert_case "execute: missing requested_reviewers in PR payload exits 3 with zero POST calls" 3 "" \
"$ONE_GET" "-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "closed" '[]'
r_mem="$(review_json 970 "$COPILOT_LOGIN" "$COPILOT_ID" true "COMMENTED" "$HEAD_SHA" "2026-11-28T10:00:00Z" "balanced")"
printf '[[%s]]\n' "$r_mem" > "$CASE_DIR/reviews.raw"
ORIG_TMPDIR="${TMPDIR:-/tmp}"
export TMPDIR="$WORK/ro-tmp"
assert_case "tmpdir resilience: status succeeds when TMPDIR is unwritable" 0 \
"pr=9
head_sha=$HEAD_SHA
state=completed
review_state=COMMENTED
reviewed_sha=$HEAD_SHA
effort_observed=balanced" \
"$THREE_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"
export TMPDIR="$ORIG_TMPDIR"

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_post 0 "HTTP/2.0 201 Created" '{"state":"PENDING"}'
export TMPDIR="$WORK/ro-tmp"
assert_case "tmpdir resilience: request --execute succeeds when TMPDIR is unwritable" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=requested
http_status=201" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute
export TMPDIR="$ORIG_TMPDIR"

reset_case
export TMPDIR="$WORK/ro-tmp"
assert_case "tmpdir resilience: --help succeeds when TMPDIR is unwritable" 0 \
"__NONEMPTY_HELP__" "" "-" "bash" --help
export TMPDIR="$ORIG_TMPDIR"

# ==========================================================================
# 10. Large (~1 MiB) POST response bodies (no SIGPIPE rc=141 under pipefail)
# ==========================================================================

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_large_post 1 "HTTP/2.0 422 Unprocessable Entity" '{"message":"Validation Failed","failure_reason":"NO_QUOTA"'
assert_case "execute: HTTP 422 with ~1 MiB JSON body emits state=unavailable without SIGPIPE" 1 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=unavailable
http_status=422
reason=NO_QUOTA" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_large_post 0 "HTTP/2.0 201 Created" '{"state":"PENDING"'
assert_case "execute: HTTP 201 with ~1 MiB JSON body emits state=requested without SIGPIPE" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=default
state=requested
http_status=201" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --execute

reset_case
set_pr 1 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
set_large_post 1 "HTTP/2.0 409 Conflict" '{"message":"Copilot code review is already pending"'
assert_case "execute: HTTP 409 with ~1 MiB JSON body emits state=requested without SIGPIPE" 0 \
"pr=9
head_sha=$HEAD_SHA
mode=execute
endpoint=POST /repos/$FIX_REPO/pulls/9/copilot-code-review
effort_requested=balanced
state=requested
http_status=409" \
"api repos/$FIX_REPO/pulls/9 --method GET
api repos/$FIX_REPO/pulls/9/copilot-code-review --method POST --include -f review_effort=balanced" \
"-" "bash" request --pr 9 -R "$FIX_REPO" --effort balanced --execute

# ==========================================================================
# 11. Retrospective coverage: login control characters & no-heredoc scan
# ==========================================================================

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[{"login":"octocat\n","id":999}]'
printf '[[]]\n' > "$CASE_DIR/reviews.raw"
assert_case "retrospective coverage: control character in requested_reviewers[].login exits 3" 3 "" \
"$ONE_GET" "-" "bash" status --pr 9 -R "$FIX_REPO"

reset_case
set_pr both 9 "$FIX_REPO" "$HEAD_SHA" "open" '[]'
jq -n --arg sha "$HEAD_SHA" \
  '[[{id: 980, user: {login: "octocat\n", id: 999}, is_copilot_code_review: false, state: "COMMENTED", commit_id: $sha, submitted_at: "2026-11-28T10:00:00Z"}]]' > "$CASE_DIR/reviews.raw"
assert_case "retrospective coverage: control character in review user.login exits 3" 3 "" \
"$TWO_GETS" "-" "bash" status --pr 9 -R "$FIX_REPO"

heredoc_hits="$(grep -n '<<' "$HELPER" || true)"
if [ -z "$heredoc_hits" ]; then
  t_ok "retrospective coverage: helper source contains no here-document or here-string"
else
  t_fail "retrospective coverage: helper source contains no here-document or here-string"
  printf '%s\n' "$heredoc_hits" | sed 's/^/    # /'
fi

t_summary
