#!/usr/bin/env bash
# test-fusion-compatibility.sh - offline checks for the Copilot Fusion
# compatibility ledger and for its pointer in the task-routing skill.
#
# .github/scripts/copilot-fusion-compatibility.tsv sits beside
# platform-capability-baseline.tsv and does a different job. The baseline
# lets retro-hygiene.sh notice that an official source changed. The ledger
# records what each kit route (exec:*) gets from Copilot Fusion on each
# surface, with the evidence behind every row. No guard script reads the
# ledger, so this suite is its schema. It reads local files only.
#
# Ledger schema - a header line, then one row per line, nine TAB-separated
# cells:
#   kit_route          exec:app, exec:cli, exec:cloud or exec:ide
#   surface            official name of the surface
#   fusion_availability
#   effort_levels
#   plan_requirements
#   unavailable_or_fallback_behavior
#                      what the evidence states; never a guess
#   evidence_class     official-docs, official-changelog, owner-observed
#                      (scoped to an exact version and OS) or unobserved
#   source_urls        https:// URLs separated by one space; only an
#                      unobserved row may say none instead
#   checked_date       YYYY-MM-DD, a real calendar day: when the row was
#                      last compared with its sources (owner-observed:
#                      the observation day)
# Every cell is non-empty printable ASCII with no leading or trailing
# space. Lines end with LF and the file ends with a newline. kit_route,
# surface and evidence_class together identify a row, so no two rows share
# all three.
#
# The first cases read the shipped ledger and skill. The fixture cases then
# prove that each rule rejects its own defect, so a rule cannot pass by
# checking nothing.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
# shellcheck source=/dev/null
. "$HERE/lib.sh"

LEDGER_REL=".github/scripts/copilot-fusion-compatibility.tsv"
LEDGER="$REPO_ROOT/$LEDGER_REL"
BASELINE="$REPO_ROOT/.github/scripts/platform-capability-baseline.tsv"
SKILL="$REPO_ROOT/.github/skills/task-routing/SKILL.md"
HEADER=$'kit_route\tsurface\tfusion_availability\teffort_levels\tplan_requirements\tunavailable_or_fallback_behavior\tevidence_class\tsource_urls\tchecked_date'

WORK=$(mktemp -d "${TMPDIR:-/tmp}/fusiontest.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

# validate_ledger <file> - print one "error:" line per violation and
# return 1 when there is any.
validate_ledger() {
  local file="$1" stray
  [ -f "$file" ] || { echo "error: ledger not found: $file"; return 1; }
  stray=$(LC_ALL=C tr -d '\11\12\40-\176' < "$file" | wc -c | tr -d '[:space:]')
  if [ "$stray" != "0" ]; then
    echo "error: $stray byte(s) outside printable ASCII, TAB and LF"
    return 1
  fi
  if [ "$(tail -c 1 "$file" | wc -l | tr -d '[:space:]')" != "1" ]; then
    echo "error: ledger must end with a newline"
    return 1
  fi
  LC_ALL=C awk -F '\t' -v header="$HEADER" '
    function bad(msg) { printf "error: line %d: %s\n", NR, msg; failed = 1 }
    function real_date(s,   y, m, d, days) {
      if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) return 0
      y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
      if (m < 1 || m > 12 || d < 1) return 0
      days = 31
      if (m == 4 || m == 6 || m == 9 || m == 11) days = 30
      if (m == 2) days = (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28
      return d <= days
    }
    NR == 1 {
      if ($0 != header) bad("header columns differ from the schema")
      next
    }
    {
      rows++
      if (NF != 9) { bad("expected 9 tab-separated cells, found " NF); next }
      for (i = 1; i <= 9; i++) {
        if ($i == "") bad("empty cell in column " i)
        else if ($i ~ /^ / || $i ~ / $/) bad("leading or trailing space in column " i)
      }
      if ($1 !~ /^exec:(app|cli|cloud|ide)$/) bad("invalid kit_route: " $1)
      if ($7 !~ /^(official-docs|official-changelog|owner-observed|unobserved)$/)
        bad("invalid evidence_class: " $7)
      if (!real_date($9)) bad("invalid checked_date: " $9)
      if (!($7 == "unobserved" && $8 == "none")) {
        if ($8 ~ /  /) bad("source_urls entries must be separated by one space")
        n = split($8, urls, " ")
        for (j = 1; j <= n; j++)
          if (urls[j] !~ "^https://[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?([/?#][^ ]*)?$")
            bad("source_urls entry is not an https:// URL with a host: " urls[j])
      }
      key = $1 "\t" $2 "\t" $7
      if (key in first)
        bad("repeats the kit_route, surface and evidence_class of line " first[key])
      else
        first[key] = NR
    }
    END {
      if (rows == 0) { print "error: ledger has no data rows"; failed = 1 }
      exit failed
    }
  ' "$file"
}

# ledger_covers_routes <file> - every kit route has at least one row.
ledger_covers_routes() {
  local file="$1" route rc=0
  [ -f "$file" ] || { echo "error: ledger not found: $file"; return 1; }
  for route in exec:app exec:cli exec:cloud exec:ide; do
    if ! cut -f 1 "$file" | grep -qx "$route"; then
      echo "error: no row for kit_route $route"
      rc=1
    fi
  done
  return "$rc"
}

# ledger_beside_baseline - both data files live in .github/scripts/.
ledger_beside_baseline() {
  [ -f "$LEDGER" ] || { echo "error: missing $LEDGER_REL"; return 1; }
  [ -f "$BASELINE" ] || { echo "error: missing ${BASELINE#"$REPO_ROOT"/}"; return 1; }
}

# skill_references_ledger <skill-file> - the skill names the ledger by its
# repository path as a whole token. The text is split at white space,
# backticks, quotes, brackets, asterisks, vertical bars, commas, semicolons
# and colons (the octal codes below), and one sentence-ending period is
# dropped.
# check-md-links.sh does not follow .tsv paths, so nothing else would
# notice a missing or renamed pointer.
skill_references_ledger() {
  [ -f "$1" ] || { echo "error: skill not found: $1"; return 1; }
  LC_ALL=C tr -s '[:space:]\140\042\047\050\051\074\076\133\135\052\174\054\073\072' \
    '[\n*]' < "$1" | sed 's/\.$//' | grep -qxF "$LEDGER_REL" || {
    echo "error: $1 does not reference $LEDGER_REL"
    return 1
  }
}

# --- the shipped ledger and skill ---------------------------------------------
expect_rc 0 "ledger sits beside the platform capability baseline" \
  ledger_beside_baseline
expect_rc 0 "shipped ledger satisfies the schema" validate_ledger "$LEDGER"
expect_rc 0 "shipped ledger has a row for every kit route" \
  ledger_covers_routes "$LEDGER"
expect_rc 0 "task-routing skill references the ledger" \
  skill_references_ledger "$SKILL"

# --- fixtures -----------------------------------------------------------------
# row <nine cells> - one ledger line.
row() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@"
}

# with_row <fixture> <nine cells> - the valid fixture plus one more row.
with_row() {
  local name="$1"
  shift
  { cat "$WORK/valid.tsv"; row "$@"; } > "$WORK/$name"
}

# rejects <message-pattern> <case-name> <fixture> - the schema must refuse
# the fixture for the stated reason, not merely fail.
rejects() {
  expect_rc_grep 1 "$1" "$2" validate_ledger "$WORK/$3"
}

{
  printf '%s\n' "$HEADER"
  row exec:app 'Example app' 'Available.' 'Standard and High.' 'All plans.' \
    'Picker absence only.' official-docs 'https://example.test/docs' 2026-01-02
  row exec:cli 'Example CLI' 'Available.' 'Standard.' 'All plans.' \
    'Not stated.' official-changelog \
    'https://example.test/a https://example.test/b' 2026-01-02
  row exec:cloud 'Example cloud' 'Seen once.' 'Standard.' 'Not exercised.' \
    'Not exercised.' owner-observed 'https://example.test/probe' 2024-02-29
  row exec:ide 'Example IDE' 'Unobserved.' 'Unobserved.' 'Unobserved.' \
    'Unobserved.' unobserved none 2026-01-02
} > "$WORK/valid.tsv"

expect_rc 0 "valid fixture passes, with an unobserved row citing none and a leap day" \
  validate_ledger "$WORK/valid.tsv"
expect_rc 0 "valid fixture covers every kit route" \
  ledger_covers_routes "$WORK/valid.tsv"

rejects "ledger not found" "missing ledger file is rejected" absent.tsv

{ printf '%s\n' "${HEADER/surface/surfaces}"; sed 1d "$WORK/valid.tsv"; } \
  > "$WORK/header.tsv"
rejects "header columns differ" "renamed header column is rejected" header.tsv

printf '%s\n' "$HEADER" > "$WORK/header-only.tsv"
rejects "no data rows" "ledger without rows is rejected" header-only.tsv

{
  cat "$WORK/valid.tsv"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' exec:app 'Example app' 'Available.' \
    'Standard.' 'All plans.' official-docs 'https://example.test/docs' 2026-01-02
} > "$WORK/short.tsv"
rejects "expected 9 tab-separated cells, found 8" \
  "row with a missing cell is rejected" short.tsv

with_row empty.tsv exec:app 'Example app' 'Available.' '' 'All plans.' \
  'Picker absence only.' official-docs 'https://example.test/docs' 2026-01-02
rejects "empty cell in column 4" "empty cell is rejected" empty.tsv

with_row padded.tsv exec:app ' Example app' 'Available.' 'Standard.' \
  'All plans.' 'Picker absence only.' official-docs 'https://example.test/docs' \
  2026-01-02
rejects "leading or trailing space in column 2" "padded cell is rejected" \
  padded.tsv

with_row non-ascii.tsv exec:app "$(printf 'Caf\303\251 app')" 'Available.' \
  'Standard.' 'All plans.' 'Picker absence only.' official-docs \
  'https://example.test/docs' 2026-01-02
rejects "outside printable ASCII" "non-ASCII byte is rejected" non-ascii.tsv

awk '{ printf "%s\r\n", $0 }' "$WORK/valid.tsv" > "$WORK/crlf.tsv"
rejects "outside printable ASCII" "CRLF line ending is rejected" crlf.tsv

printf '%s' "$(cat "$WORK/valid.tsv")" > "$WORK/no-newline.tsv"
rejects "must end with a newline" "missing final newline is rejected" \
  no-newline.tsv

with_row route.tsv exec:web 'Example web' 'Available.' 'Standard.' 'All plans.' \
  'Picker absence only.' official-docs 'https://example.test/docs' 2026-01-02
rejects "invalid kit_route: exec:web" "unknown kit_route is rejected" route.tsv

with_row class.tsv exec:app 'Example app' 'Available.' 'Standard.' 'All plans.' \
  'Picker absence only.' rumor 'https://example.test/docs' 2026-01-02
rejects "invalid evidence_class: rumor" "unknown evidence_class is rejected" \
  class.tsv

with_row month.tsv exec:app 'Example app' 'Available.' 'Standard.' 'All plans.' \
  'Picker absence only.' official-docs 'https://example.test/docs' 2026-13-01
rejects "invalid checked_date: 2026-13-01" \
  "checked_date with an impossible month is rejected" month.tsv

with_row day.tsv exec:app 'Example app' 'Available.' 'Standard.' 'All plans.' \
  'Picker absence only.' official-changelog 'https://example.test/docs' 2026-02-31
rejects "invalid checked_date: 2026-02-31" \
  "checked_date with an impossible day is rejected" day.tsv

with_row shape.tsv exec:app 'Example app' 'Available.' 'Standard.' 'All plans.' \
  'Picker absence only.' official-changelog 'https://example.test/docs' 26-01-02
rejects "invalid checked_date: 26-01-02" \
  "checked_date that is not YYYY-MM-DD is rejected" shape.tsv

with_row unsourced.tsv exec:app 'Example app' 'Available.' 'Standard.' \
  'All plans.' 'Picker absence only.' official-docs none 2026-01-02
rejects "not an https:// URL with a host: none" \
  "sourced row citing none is rejected" unsourced.tsv

with_row http.tsv exec:app 'Example app' 'Available.' 'Standard.' 'All plans.' \
  'Picker absence only.' official-changelog 'http://example.test/a' 2026-01-02
rejects "not an https:// URL with a host: http://example.test/a" \
  "non-https source URL is rejected" http.tsv

n=0
for url in 'https:///docs' 'https://?q' 'https://#note' 'https://:443/path'; do
  n=$((n + 1))
  with_row "host$n.tsv" exec:app 'Example app' 'Available.' 'Standard.' \
    'All plans.' 'Picker absence only.' official-changelog "$url" 2026-01-02
  rejects "not an https:// URL with a host: " \
    "source URL without a host is rejected ($url)" "host$n.tsv"
done

with_row spacing.tsv exec:app 'Example app' 'Available.' 'Standard.' \
  'All plans.' 'Picker absence only.' official-changelog \
  'https://example.test/a  https://example.test/b' 2026-01-02
rejects "separated by one space" "double-spaced source URLs are rejected" \
  spacing.tsv

{ cat "$WORK/valid.tsv"; sed -n 2p "$WORK/valid.tsv"; } > "$WORK/duplicate.tsv"
rejects "repeats the kit_route, surface and evidence_class of line 2" \
  "repeated row is rejected" duplicate.tsv

with_row key.tsv exec:app 'Example app' 'Unavailable.' 'Standard.' 'All plans.' \
  'Picker absence only.' official-docs 'https://example.test/other' 2026-01-03
rejects "repeats the kit_route, surface and evidence_class of line 2" \
  "conflicting row for the same route, surface and class is rejected" key.tsv

grep -v '^exec:ide' "$WORK/valid.tsv" > "$WORK/no-ide.tsv"
expect_rc_grep 1 "no row for kit_route exec:ide" \
  "ledger without a kit route is rejected" ledger_covers_routes "$WORK/no-ide.tsv"

printf '%s\n' "Fusion facts: $LEDGER_REL (dated, sourced rows)." \
  > "$WORK/skill-with-pointer.md"
expect_rc 0 "skill fixture that names the ledger passes" \
  skill_references_ledger "$WORK/skill-with-pointer.md"

printf '%s\n' "The facts are in $LEDGER_REL." > "$WORK/skill-sentence-end.md"
expect_rc 0 "pointer at the end of a sentence passes" \
  skill_references_ledger "$WORK/skill-sentence-end.md"

printf '%s\n' 'Fusion facts live somewhere else.' > "$WORK/skill-without-pointer.md"
expect_rc_grep 1 "does not reference" \
  "skill fixture without the pointer is rejected" \
  skill_references_ledger "$WORK/skill-without-pointer.md"

n=0
for suffix in .bak '~' +old; do
  n=$((n + 1))
  printf '%s\n' "Fusion facts: $LEDGER_REL$suffix (stale copy)." \
    > "$WORK/skill-other$n.md"
  expect_rc_grep 1 "does not reference" \
    "pointer to another file with the same prefix is rejected ($suffix)" \
    skill_references_ledger "$WORK/skill-other$n.md"
done

t_summary
