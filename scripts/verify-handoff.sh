#!/usr/bin/env bash
#
# BEGIN USAGE
# verify-handoff.sh: structural check of delivery maps and execution packets.
#
#   verify-handoff.sh --delivery <dir> --with <upstream-path>... [--wip N]
#       06-delivery-map.md (Gate 5): Now/Next/Later sections, SLICE fields, at
#       least one and at most N (default 1) Now slices, no task detail in the
#       map, and the Trace Graph Contract at stage "delivery".
#
#   verify-handoff.sh --handoff <dir> --with <upstream-path>... [--max-ac N]
#                     [--expect-requirements "vNNN sha256:.."] [--expect-design ..]
#                     [--expect-delivery ..] [--expect-toolkit-version ..]
#       07-execution-handoff.md (Gate 6): every packet field, an empty blocking
#       question list, a Now slice, complete task packets with 1..N (default 7)
#       fully specified acceptance criteria tied to the task's verification
#       items, no file scope or estimates, upstream hashes equal to the expected
#       approved baselines, and the Trace Graph Contract at stage "handoff".
#
# --with passes the upstream artifacts (approved requirements, design, and for
# --handoff the approved delivery map) so links resolve. Structure only.
# Exit 0 pass, 1 findings, 2 usage.
# END USAGE

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
. "$HERE/lib.sh"

MODE=""
DIR=""
WIP=1
MAXAC=7
EXP_REQ=""; EXP_DES=""; EXP_DEL=""; EXP_TK=""
WITH=()
while [ $# -gt 0 ]; do
  case "$1" in
    --delivery) [ $# -ge 2 ] || pex_usage "$0"; MODE="delivery"; DIR="$2"; shift 2 ;;
    --handoff) [ $# -ge 2 ] || pex_usage "$0"; MODE="handoff"; DIR="$2"; shift 2 ;;
    --with) [ $# -ge 2 ] || pex_usage "$0"; WITH+=("$2"); shift 2 ;;
    --wip) [ $# -ge 2 ] || pex_usage "$0"; WIP="$2"; shift 2 ;;
    --max-ac) [ $# -ge 2 ] || pex_usage "$0"; MAXAC="$2"; shift 2 ;;
    --expect-requirements) [ $# -ge 2 ] || pex_usage "$0"; EXP_REQ="$2"; shift 2 ;;
    --expect-design) [ $# -ge 2 ] || pex_usage "$0"; EXP_DES="$2"; shift 2 ;;
    --expect-delivery) [ $# -ge 2 ] || pex_usage "$0"; EXP_DEL="$2"; shift 2 ;;
    --expect-toolkit-version) [ $# -ge 2 ] || pex_usage "$0"; EXP_TK="$2"; shift 2 ;;
    -h|--help) pex_usage "$0" ;;
    *) pex_usage "$0" ;;
  esac
done
[ -n "$MODE" ] && [ -d "$DIR" ] || pex_usage "$0"

FAIL=0
fail() { FAIL=1; }
TSV="$(mktemp "${TMPDIR:-/tmp}/pex-vho.XXXXXX")"
UP="$(mktemp "${TMPDIR:-/tmp}/pex-vho-up.XXXXXX")"
trap 'rm -f "$TSV" "$UP"' EXIT

UPFILES=()
for w in ${WITH[@]+"${WITH[@]}"}; do
  if [ -d "$w" ]; then
    while IFS= read -r f; do UPFILES+=("$f"); done < <(find "$w" -type f -name '*.md' | LC_ALL=C sort)
  elif [ -f "$w" ]; then
    UPFILES+=("$w")
  fi
done
: > "$UP"
[ "${#UPFILES[@]}" -gt 0 ] && pex_nodes "${UPFILES[@]}" > "$UP"

placeholders() {
  if grep -q '^PLACEHOLDER' "$TSV"; then
    awk -F'\t' '$1 == "PLACEHOLDER" { printf "verify: %s:%s unresolved placeholder: %s\n", $2, $3, $4 }' "$TSV"
    fail
  fi
}

# ---------------------------------------------------------------------------------
if [ "$MODE" = "delivery" ]; then
  MAP="$DIR/06-delivery-map.md"
  [ -f "$MAP" ] || { printf 'verify: missing %s\n' "$MAP"; printf 'verify-handoff: FAILED\n'; exit 1; }
  pex_nodes "$MAP" > "$TSV"
  placeholders
  pex_check_sections "$MAP" "Now" "Next" "Later" "Dependencies and decoupling" || fail
  [ "$(pex_count_nodes "$TSV" SLICE)" -ge 1 ] || { printf 'verify: delivery map has no SLICE- node\n'; fail; }
  pex_check_fields "$TSV" SLICE "Owning-gate Links Horizon Order Actor-outcome Includes Dependencies" || fail
  pex_check_enum "$TSV" SLICE Horizon '^(now|next|later)$' || fail
  pex_check_enum "$TSV" SLICE Order '^[0-9]+$' || fail
  if [ "$(pex_count_nodes "$TSV" TASK)" -gt 0 ]; then
    printf 'verify: %s contains TASK- nodes; task detail belongs only in the Now slice'"'"'s execution handoff\n' "$MAP"; fail
  fi
  NOW="$(awk -F'\t' '$1 == "FIELD" && $2 ~ /^SLICE-/ && $3 == "Horizon" && $4 == "now" { c++ } END { print c + 0 }' "$TSV")"
  [ "$NOW" -ge 1 ] || { printf 'verify: no slice has Horizon: now\n'; fail; }
  [ "$NOW" -le "$WIP" ] || { printf 'verify: %s Now slices exceed the WIP limit of %s\n' "$NOW" "$WIP"; fail; }
  bash "$HERE/trace.sh" --stage delivery "$MAP" ${UPFILES[@]+"${UPFILES[@]}"} || fail
  if [ "$FAIL" -ne 0 ]; then printf 'verify-handoff: FAILED — delivery map\n'; exit 1; fi
  printf 'verify-handoff: ok — delivery map %s\n' "$MAP"
  exit 0
fi

# ---------------------------------------------------------------------------------
PACKET="$DIR/07-execution-handoff.md"
[ -f "$PACKET" ] || { printf 'verify: missing %s\n' "$PACKET"; printf 'verify-handoff: FAILED\n'; exit 1; }
pex_nodes "$PACKET" > "$TSV"
placeholders

grep -qxF "## Packet" "$PACKET" || { printf 'verify: %s missing "## Packet"\n' "$PACKET"; fail; }
for k in Initiative Requirements-baseline Design-baseline Delivery-baseline Slice Repository Target-branch \
         Base-sha Clean-tree-policy Prohibited-paths Agent-toolkit-version Agent-toolkit-commit \
         Build-test-constraints Handoff-consumption; do
  v="$(pex_section_field "$PACKET" Packet "$k")"
  [ -n "$v" ] || { printf 'verify: packet field %s is missing or empty\n' "$k"; fail; }
done

BASE="$(pex_section_field "$PACKET" Packet Base-sha)"
REPO="$(pex_section_field "$PACKET" Packet Repository)"
case "$BASE" in
  none) case "$REPO" in none*) ;; *) printf 'verify: Base-sha is none but Repository names an existing repository; record its immutable base SHA\n'; fail ;; esac ;;
  *) printf '%s' "$BASE" | grep -qE '^[0-9a-f]{40}$' || { printf 'verify: Base-sha must be a full 40-hex commit or none (got %s)\n' "$BASE"; fail; } ;;
esac

for pair in "Requirements-baseline|$EXP_REQ" "Design-baseline|$EXP_DES" "Delivery-baseline|$EXP_DEL" "Agent-toolkit-version|$EXP_TK"; do
  k="${pair%%|*}"; want="${pair#*|}"
  [ -n "$want" ] || continue
  got="$(pex_section_field "$PACKET" Packet "$k")"
  [ "$got" = "$want" ] || { printf 'verify: packet %s is "%s" but the current approved value is "%s" (stale upstream)\n' "$k" "$got" "$want"; fail; }
done

SLICE="$(pex_section_field "$PACKET" Packet Slice)"
if ! awk -F'\t' -v s="$SLICE" '$1 == "FIELD" && $2 == s && $3 == "Horizon" && $4 == "now" { ok = 1 } END { exit ok ? 0 : 1 }' "$UP"; then
  printf 'verify: packet Slice %s is not a Horizon: now slice in the approved delivery map\n' "$SLICE"; fail
fi

BQ="$(pex_section_body "$PACKET" "Blocking questions" | grep -v '^[[:space:]]*$' | grep -v '^>' || true)"
if [ "$BQ" != "none" ]; then
  printf 'verify: "## Blocking questions" must be exactly "none" at handoff (got: %s)\n' "$(printf '%s' "$BQ" | tr '\n' ' ')"; fail
fi
pex_check_sections "$PACKET" "Accepted non-blocking uncertainties" "Approvals and residual-risk acceptance" "Change control" || fail

if grep -qiE '^#{2,3} Files in scope' "$PACKET" || awk -F'\t' '$1 == "FIELD" && ($3 == "Files-in-scope" || $3 == "Estimate") { f = 1 } END { exit f ? 0 : 1 }' "$TSV"; then
  printf 'verify: the packet prescribes file scope or estimates; the execution planner owns those\n'; fail
fi

[ "$(pex_count_nodes "$TSV" TASK)" -ge 1 ] || { printf 'verify: packet has no TASK- node\n'; fail; }
pex_check_fields "$TSV" TASK "Owning-gate Links Verification Problem Actor Outcome Business-value Risk-class \
Risk-class-rationale Smallest-viable-slice Why-not-smaller Blast-radius In-scope Out-of-scope Fixed-decisions \
Delegated-choices Constraints Permissions-and-dependencies Migration Rollout Rollback Observability Documentation Open-questions" || fail
pex_check_enum "$TSV" TASK Risk-class '^(routine|standard|sensitive)$' || fail

awk -F'\t' -v maxac="$MAXAC" -v slice="$SLICE" '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function e(x, m) { printf "verify: %s %s — %s\n", at[x], x, m; bad = 1 }
  $1 == "NODE" && $2 ~ /^TASK-/ { ids[++n] = $2; at[$2] = $3 ":" $4 }
  $1 == "FIELD" && $2 ~ /^TASK-/ && $3 == "Verification" { ver[$2] = "," $4 "," ; gsub(/ /, "", ver[$2]) }
  $1 == "FIELD" && $2 ~ /^TASK-/ && $3 == "Links" { lk[$2] = "," $4 ","; gsub(/ /, "", lk[$2]) }
  $1 == "SUB" && $2 ~ /^TASK-/ && $3 == "Acceptance criteria" { hasac[$2] = 1 }
  $1 == "ROW" && $2 ~ /^TASK-/ && $3 == "Acceptance criteria" {
    row = $4
    m = split(row, c, "|")
    first = trim(c[2])
    if (first == "AC" || first ~ /^-+$/) next
    rows[$2]++
    if (m - 2 != 8) { e($2, "acceptance row \"" first "\" must have 8 cells (AC, Criterion, Verification, Environment, Fixtures, Tolerance, Method, Evidence owner)"); next }
    if (first !~ /^AC[0-9]+$/) e($2, "acceptance row id \"" first "\" must be AC<n>")
    for (j = 2; j <= 9; j++) if (trim(c[j]) == "") e($2, first " has an empty cell")
    v = trim(c[4])
    if (v !~ /^VER-[0-9][0-9][0-9]+$/) e($2, first " Verification cell must be one VER id")
    else if (index(ver[$2], "," v ",") == 0) e($2, first " cites " v ", which is not in the task Verification field")
  }
  END {
    for (i = 1; i <= n; i++) {
      x = ids[i]
      if (!hasac[x]) e(x, "missing ### Acceptance criteria table")
      else if (rows[x] < 1 || rows[x] > maxac) e(x, "has " rows[x] + 0 " acceptance criteria; one task carries 1.." maxac " (split the slice into more tasks)")
      if (slice != "" && index(lk[x], "," slice ",") == 0) e(x, "does not link the packet slice " slice)
    }
    exit bad
  }' "$TSV" || fail

bash "$HERE/trace.sh" --stage handoff "$PACKET" ${UPFILES[@]+"${UPFILES[@]}"} || fail

if [ "$FAIL" -ne 0 ]; then printf 'verify-handoff: FAILED — execution packet\n'; exit 1; fi
printf 'verify-handoff: ok — execution packet %s\n' "$PACKET"
