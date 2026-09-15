#!/usr/bin/env bash
#
# BEGIN USAGE
# verify-design.sh: structural check of decision records and design candidates.
#
#   verify-design.sh --decisions <file-or-dir>... [--require-decided-gate N]
#       Decision records only (Gates 1-4). Each proposal must carry at least two
#       options with evidence, pros, cons, risks, cost/time, reversibility and
#       downstream consequences, a defer/status-quo consequence, a
#       recommendation with confidence, and EMPTY human-decision fields. Every
#       appended "### Record N - decided" entry must carry the human decision,
#       reason, candidate hash, receipt, and acknowledged consequences.
#       --require-decided-gate N additionally fails while any record owned by
#       gate N is still proposed.
#
#   verify-design.sh --design <dir> --requirements <dir> [--profile P]
#                    [--diagram-format mermaid|plantuml|structurizr|text-only]
#                    [--with <path>]...
#       A design candidate (Gate 4): 03/04/05 artifacts plus adr/ and
#       decisions/ inside <dir> (or passed with --with), every required section,
#       stack and database selection that compare alternatives and name exit
#       cost, ADR fields, decided governing decisions, and the Trace Graph
#       Contract at stage "design" together with the approved requirements.
#
# Structure only; it never says a design is good. Exit 0 pass, 1 findings, 2 usage.
# END USAGE

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
. "$HERE/lib.sh"

MODE=""
DECISION_INPUTS=()
DESIGN=""
REQUIREMENTS=""
PROFILE=""
DIAGRAM="mermaid"
REQUIRE_GATE=""
WITH=()
while [ $# -gt 0 ]; do
  case "$1" in
    --decisions) MODE="decisions"; shift
      while [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; do DECISION_INPUTS+=("$1"); shift; done ;;
    --require-decided-gate) [ $# -ge 2 ] || pex_usage "$0"; REQUIRE_GATE="$2"; shift 2 ;;
    --design) [ $# -ge 2 ] || pex_usage "$0"; MODE="design"; DESIGN="$2"; shift 2 ;;
    --requirements) [ $# -ge 2 ] || pex_usage "$0"; REQUIREMENTS="$2"; shift 2 ;;
    --profile) [ $# -ge 2 ] || pex_usage "$0"; PROFILE="$2"; shift 2 ;;
    --diagram-format) [ $# -ge 2 ] || pex_usage "$0"; DIAGRAM="$2"; shift 2 ;;
    --with) [ $# -ge 2 ] || pex_usage "$0"; WITH+=("$2"); shift 2 ;;
    -h|--help) pex_usage "$0" ;;
    *) pex_usage "$0" ;;
  esac
done
[ -n "$MODE" ] || pex_usage "$0"

FAIL=0
fail() { FAIL=1; }
TSV="$(mktemp "${TMPDIR:-/tmp}/pex-vdes.XXXXXX")"
trap 'rm -f "$TSV"' EXIT

expand() { # paths... → Markdown files, sorted
  local p
  for p in "$@"; do
    if [ -d "$p" ]; then find "$p" -type f -name '*.md' | LC_ALL=C sort
    elif [ -f "$p" ]; then printf '%s\n' "$p"
    fi
  done
}

# --- decision records ----------------------------------------------------------
check_decisions() { # files...
  [ $# -gt 0 ] || return 0
  pex_nodes "$@" > "$TSV"
  if awk -F'\t' '$1 == "PLACEHOLDER" { printf "verify: %s:%s unresolved placeholder: %s\n", $2, $3, $4; bad = 1 } END { exit bad }' "$TSV"; then :; else fail; fi
  pex_check_fields "$TSV" DEC "Owning-gate Status Owner Required-by Links Evidence Supersedes" || fail
  pex_check_enum "$TSV" DEC Status '^proposed$' || fail
  pex_check_enum "$TSV" DEC Owning-gate '^[1-6]$' || fail
  awk -F'\t' -v reqgate="$REQUIRE_GATE" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function e(x, m) { printf "verify: %s %s — %s\n", at[x], x, m; bad = 1 }
    $1 == "NODE" && $2 ~ /^DEC-/ { if (!($2 in at)) ids[++n] = $2; at[$2] = $3 ":" $4 }
    $1 == "FIELD" && $2 ~ /^DEC-/ { f[$2, $3] = trim($4) }
    $1 == "SUB" && $2 ~ /^DEC-/ {
      s = $3
      if (s ~ /^Option [A-Za-z0-9]+ - ./) { opts[$2]++; optname[$2, opts[$2]] = s }
      if (s ~ /^Record [0-9]+ - /) { recs[$2]++; recname[$2, recs[$2]] = s }
      seen[$2, s] = 1
    }
    $1 == "SFIELD" && $2 ~ /^DEC-/ { sf[$2, $3, $4] = trim($5); shas[$2, $3, $4] = 1 }
    END {
      optkeys = "Pros|Cons|Risks|Cost/time|Reversibility|Downstream consequences"
      nk = split(optkeys, ok, "|")
      for (i = 1; i <= n; i++) {
        x = ids[i]
        if (opts[x] < 2) e(x, "needs at least two viable options (### Option A - name, ### Option B - name)")
        for (j = 1; j <= opts[x]; j++)
          for (k = 1; k <= nk; k++)
            if (sf[x, optname[x, j], ok[k]] == "") e(x, "\"" optname[x, j] "\" is missing " ok[k])
        if (!seen[x, "Defer/status quo"] || sf[x, "Defer/status quo", "Consequence"] == "")
          e(x, "needs ### Defer/status quo with a Consequence (or \"not meaningful because ...\")")
        r = "Recommendation"
        if (!seen[x, r]) e(x, "needs a ### Recommendation subsection")
        if (sf[x, r, "Agent recommendation"] == "") e(x, "Agent recommendation is empty")
        if (sf[x, r, "Confidence"] !~ /^(low|medium|high)$/) e(x, "Confidence must be low, medium or high")
        split("Human decision|Reason|Candidate hash|Receipt source/reference|Consequences acknowledged", hk, "|")
        for (k = 1; k <= 5; k++) {
          if (!shas[x, r, hk[k]]) e(x, "proposal is missing the empty \"" hk[k] ":\" field")
          else if (sf[x, r, hk[k]] != "") e(x, "proposal has \"" hk[k] "\" filled — only pex.sh decide records a human decision, in an appended Record")
        }
        status = "proposed"
        for (j = 1; j <= recs[x]; j++) {
          rn = recname[x, j]
          st = sf[x, rn, "Status"]
          if (st == "decided") {
            split("Option|Human decision|Human|Capacity|Reason|Candidate hash|Receipt source/reference|Consequences acknowledged", dk, "|")
            for (k = 1; k <= 8; k++) if (sf[x, rn, dk[k]] == "") e(x, "\"" rn "\" is decided but " dk[k] " is empty")
            if (sf[x, rn, "Candidate hash"] !~ /^sha256:[0-9a-f]+$/) e(x, "\"" rn "\" Candidate hash must be sha256:<hex>")
            matched = (sf[x, rn, "Option"] == "Defer/status quo")
            for (k = 1; k <= opts[x]; k++) if (sf[x, rn, "Option"] == optname[x, k]) matched = 1
            if (!matched) e(x, "\"" rn "\" Option \"" sf[x, rn, "Option"] "\" is not one of the proposed options")
          } else if (st == "superseded") {
            split("Superseded-by|Human|Reason|Receipt source/reference", sk, "|")
            for (k = 1; k <= 4; k++) if (sf[x, rn, sk[k]] == "") e(x, "\"" rn "\" is superseded but " sk[k] " is empty")
          } else {
            e(x, "\"" rn "\" has unknown Status \"" st "\"")
          }
          status = st
        }
        if (reqgate != "" && f[x, "Owning-gate"] == reqgate && status == "proposed")
          e(x, "gate " reqgate " decision is still proposed; a named human must decide it (pex.sh decide)")
      }
      exit bad
    }' "$TSV" || fail
}

if [ "$MODE" = "decisions" ]; then
  FILES=()
  while IFS= read -r f; do FILES+=("$f"); done < <(expand ${DECISION_INPUTS[@]+"${DECISION_INPUTS[@]}"})
  check_decisions ${FILES[@]+"${FILES[@]}"}
  if [ "$FAIL" -ne 0 ]; then printf 'verify-design: FAILED — decision records\n'; exit 1; fi
  printf 'verify-design: ok — %s decision record file(s)\n' "${#FILES[@]}"
  exit 0
fi

# --- design candidate ------------------------------------------------------------
[ -d "$DESIGN" ] || pex_usage "$0"
[ -n "$REQUIREMENTS" ] && [ -d "$REQUIREMENTS" ] || { printf 'verify: --requirements <dir> (the approved requirements artifacts) is required\n'; exit 2; }

OPTIONS="$DESIGN/03-options.md"
SYSDES="$DESIGN/04-system-design.md"
DATARISK="$DESIGN/05-data-and-risk.md"
for f in "$OPTIONS" "$SYSDES" "$DATARISK"; do
  [ -f "$f" ] || { printf 'verify: missing %s\n' "$f"; FAIL=1; }
done
if [ "$FAIL" -ne 0 ]; then printf 'verify-design: FAILED — required artifacts missing\n'; exit 1; fi

DEC_FILES=()
while IFS= read -r f; do DEC_FILES+=("$f"); done < <(
  expand "$DESIGN/decisions" ${WITH[@]+"${WITH[@]}"} | grep -E '(^|/)DEC-[0-9]{3,}\.md$' || true)
ADR_FILES=()
while IFS= read -r f; do ADR_FILES+=("$f"); done < <(expand "$DESIGN/adr")

check_decisions ${DEC_FILES[@]+"${DEC_FILES[@]}"}

pex_nodes "$OPTIONS" "$SYSDES" "$DATARISK" ${ADR_FILES[@]+"${ADR_FILES[@]}"} > "$TSV"
if grep -q '^PLACEHOLDER' "$TSV"; then
  awk -F'\t' '$1 == "PLACEHOLDER" { printf "verify: %s:%s unresolved placeholder: %s\n", $2, $3, $4 }' "$TSV"
  fail
fi

pex_check_sections "$OPTIONS" "Decision drivers" "Paths considered" "Spikes" "Decision records" || fail
pex_check_sections "$SYSDES" "System context" "Containers and boundaries" "Integrations and public contracts" \
  "Deployment" "Runtime flows" "Failure, retry, idempotency and consistency" "Observability" "Capacity" \
  "Rollout" "Rollback" "Operational ownership" "Stack selection" "Delegated to implementation" || fail
pex_check_sections "$DATARISK" "Data concepts and ownership" "Classification, purpose and access" \
  "Retention, residency and deletion" "Lineage and quality" "Migration and reconciliation" \
  "Database selection" "Compliance" "Failure modes" || fail

if [ "$PROFILE" = "sensitive" ]; then
  PEX_NO_NA=1 pex_check_sections "$SYSDES" "Trust boundaries" || fail
  PEX_NO_NA=1 pex_check_sections "$DATARISK" "Backup, restore and recovery" "Threat analysis" "Abuse cases" "Privacy" || fail
else
  pex_check_sections "$SYSDES" "Trust boundaries" || fail
  pex_check_sections "$DATARISK" "Backup, restore and recovery" "Threat analysis" "Abuse cases" "Privacy" || fail
fi

# Stack and database choices must compare alternatives and name exit cost and
# the governing decision, unless genuinely not applicable.
for pair in "$SYSDES|Stack selection" "$DATARISK|Database selection"; do
  f="${pair%%|*}"; h="${pair#*|}"
  body="$(pex_section_body "$f" "$h")"
  if printf '%s\n' "$body" | grep -qi '^not applicable'; then continue; fi
  printf '%s\n' "$body" | grep -qi 'alternative' || { printf 'verify: %s "## %s" compares no alternatives\n' "$f" "$h"; fail; }
  printf '%s\n' "$body" | grep -qiE 'exit (cost|path)|migration cost' || { printf 'verify: %s "## %s" names no exit or migration cost\n' "$f" "$h"; fail; }
  printf '%s\n' "$body" | grep -qE 'DEC-[0-9]{3}' || { printf 'verify: %s "## %s" cites no governing DEC\n' "$f" "$h"; fail; }
done

case "$DIAGRAM" in
  mermaid)     grep -q '^```mermaid' "$SYSDES" || { printf 'verify: %s has no mermaid diagram (diagram_format=mermaid)\n' "$SYSDES"; fail; } ;;
  plantuml)    grep -qE '^```plantuml|@startuml' "$SYSDES" || { printf 'verify: %s has no PlantUML diagram\n' "$SYSDES"; fail; } ;;
  structurizr) grep -qE '^```structurizr|workspace[[:space:]]*\{' "$SYSDES" || { printf 'verify: %s has no Structurizr DSL\n' "$SYSDES"; fail; } ;;
  text-only)   : ;;
  *) printf 'verify: unknown diagram format %s\n' "$DIAGRAM"; fail ;;
esac

pex_scan_prohibited "$OPTIONS" "$SYSDES" "$DATARISK" ${ADR_FILES[@]+"${ADR_FILES[@]}"} || fail
if [ -d "$DESIGN/evidence" ]; then bash "$HERE/verify-evidence.sh" "$DESIGN/evidence" || fail; fi

pex_check_fields "$TSV" ADR "Owning-gate Links Governing-decision Context Decision Consequences Reversibility" || fail
pex_check_fields "$TSV" RISK "Owning-gate Links Statement Likelihood Impact Treatment Acceptance-owner Residual" || fail
pex_check_enum "$TSV" RISK Residual '^(yes|no)$' || fail

bash "$HERE/trace.sh" --stage design "$REQUIREMENTS" "$OPTIONS" "$SYSDES" "$DATARISK" \
  ${ADR_FILES[@]+"${ADR_FILES[@]}"} ${DEC_FILES[@]+"${DEC_FILES[@]}"} || fail

if [ "$FAIL" -ne 0 ]; then printf 'verify-design: FAILED\n'; exit 1; fi
printf 'verify-design: ok — %s\n' "$DESIGN"
