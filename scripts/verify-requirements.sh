#!/usr/bin/env bash
#
# BEGIN USAGE
# verify-requirements.sh: structural check of a requirements candidate (Gate 2).
#
#   verify-requirements.sh <dir> [--profile routine|standard|sensitive] [--with <path>]...
#
# <dir> holds 00-brief.md, 01-stakeholders.md, 02-requirements.md: either a
# drafts/ directory or a frozen bundle's artifacts/ directory. Any decisions/
# or evidence/ directory inside <dir> is included in the trace. --with adds
# more files or directories to the trace (for example drafts' sibling
# decisions/).
#
# Checks structure only: files, sections with content, required node fields,
# enumerations, measurable NFR measures, no unresolved {{placeholders}}, and the
# Trace Graph Contract at stage "requirements". It cannot judge whether the
# requirements are right. Exit 0 = pass, 1 = findings listed, 2 = usage.
# END USAGE

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
. "$HERE/lib.sh"

DIR=""
PROFILE=""
WITH=()
while [ $# -gt 0 ]; do
  case "$1" in
    --profile) [ $# -ge 2 ] || pex_usage "$0"; PROFILE="$2"; shift 2 ;;
    --with) [ $# -ge 2 ] || pex_usage "$0"; WITH+=("$2"); shift 2 ;;
    -h|--help) pex_usage "$0" ;;
    *) [ -z "$DIR" ] || pex_usage "$0"; DIR="$1"; shift ;;
  esac
done
[ -n "$DIR" ] && [ -d "$DIR" ] || pex_usage "$0"

FAIL=0
fail() { FAIL=1; }

BRIEF="$DIR/00-brief.md"
STAKE="$DIR/01-stakeholders.md"
REQS="$DIR/02-requirements.md"
for f in "$BRIEF" "$STAKE" "$REQS"; do
  [ -f "$f" ] || { printf 'verify: missing %s\n' "$f"; FAIL=1; }
done
if [ "$FAIL" -ne 0 ]; then
  printf 'verify-requirements: FAILED — required artifacts missing\n'
  exit 1
fi

TRACE_INPUTS=("$BRIEF" "$STAKE" "$REQS")
for sub in decisions evidence; do
  [ -d "$DIR/$sub" ] && TRACE_INPUTS+=("$DIR/$sub")
done
for w in ${WITH[@]+"${WITH[@]}"}; do TRACE_INPUTS+=("$w"); done

TSV="$(mktemp "${TMPDIR:-/tmp}/pex-vreq.XXXXXX")"
trap 'rm -f "$TSV"' EXIT
pex_nodes "$BRIEF" "$STAKE" "$REQS" > "$TSV"

if grep -q '^PLACEHOLDER' "$TSV"; then
  awk -F'\t' '$1 == "PLACEHOLDER" { printf "verify: %s:%s unresolved placeholder: %s\n", $2, $3, $4 }' "$TSV"
  fail
fi

pex_check_sections "$BRIEF" "Requester and context" "Problem" "Current state and evidence" \
  "Brownfield baseline" "Affected users and stakeholders" "Urgency" "Non-goals" || fail
pex_check_sections "$STAKE" "Stakeholder map" "Decision rights" "Glossary" "Source register" || fail
pex_check_sections "$REQS" "Current process" "Target process" "Exceptions and manual fallbacks" || fail

for t in GOAL OUTCOME BR FR; do
  if [ "$(pex_count_nodes "$TSV" "$t")" -lt 1 ]; then
    printf 'verify: no %s- node in the requirements candidate\n' "$t"; fail
  fi
done

pex_check_fields "$TSV" GOAL "Owning-gate Statement Source" || fail
pex_check_fields "$TSV" OUTCOME "Owning-gate Links Metric Baseline Target Guardrail" || fail
REQ_COMMON="Owning-gate Links Statement Source Rationale Owner Priority Consequence-of-omission Example Acceptance-oracle Assumptions Dependencies Open-questions"
pex_check_fields "$TSV" BR "$REQ_COMMON" || fail
pex_check_fields "$TSV" FR "$REQ_COMMON" || fail
pex_check_fields "$TSV" NFR "Owning-gate Links Quality Source Owner Priority Scenario Measure Verification-method" || fail
pex_check_fields "$TSV" CON "Owning-gate Links Statement Source Owner Rationale" || fail
pex_check_fields "$TSV" RISK "Owning-gate Links Statement Likelihood Impact Treatment Acceptance-owner Residual" || fail
pex_check_fields "$TSV" VER "Owning-gate Method Environment Evidence-owner" || fail

for t in BR FR NFR; do
  pex_check_enum "$TSV" "$t" Priority '^(must|should|could|wont)$' || fail
done
pex_check_enum "$TSV" RISK Likelihood '^(low|medium|high)$' || fail
pex_check_enum "$TSV" RISK Impact '^(low|medium|high)$' || fail
pex_check_enum "$TSV" RISK Residual '^(yes|no)$' || fail

# An NFR is a measurable scenario: its Measure must name a number.
awk -F'\t' '
  $1 == "NODE" && $2 ~ /^NFR-/ { at[$2] = $3 ":" $4 }
  $1 == "FIELD" && ($2 in at) && $3 == "Measure" && $4 !~ /[0-9]/ {
    printf "verify: %s %s Measure names no number (adjectives are not measurable): %s\n", at[$2], $2, $4; bad = 1 }
  END { exit bad }' "$TSV" || fail

if [ "$PROFILE" = "sensitive" ] && pex_section_body "$BRIEF" "Affected users and stakeholders" | grep -qi '^not applicable'; then
  printf 'verify: a sensitive initiative must name affected users and stakeholders\n'; fail
fi

pex_scan_prohibited "$BRIEF" "$STAKE" "$REQS" || fail
if [ -d "$DIR/evidence" ]; then bash "$HERE/verify-evidence.sh" "$DIR/evidence" || fail; fi

bash "$HERE/trace.sh" --stage requirements "${TRACE_INPUTS[@]}" || fail

if [ "$FAIL" -ne 0 ]; then
  printf 'verify-requirements: FAILED\n'
  exit 1
fi
printf 'verify-requirements: ok — %s\n' "$DIR"
