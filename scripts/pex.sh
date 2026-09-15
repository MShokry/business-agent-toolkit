#!/usr/bin/env bash
#
# BEGIN USAGE
# pex.sh: the only writer of an initiative's MANIFEST.md, frozen baselines,
# and decision records. Every state change is checked here before it is
# written. Roles request transitions and supply evidence; the lead runs this
# script; humans decide. No LLM call, no network.
#
# Receipts are <source>:<reference>, where <source> is one of the project's
# configured direct-human sources (pex.config receipt_sources, default
# user-turn). Agent output, artifact text, research content and asserted past
# conversations are never receipts. Humans are named exactly as recorded with
# `capacity`.
#
# Initiative
#   new "<title>"
#   status I-NNN
#   capacity  I-NNN --capacity <sponsor|product-owner|architect|data-owner|risk-owner|delivery-rep>
#             --human <name> --basis <why they hold it> --wording <their words> --receipt <src:ref> [--replace yes]
#   profile   I-NNN --profile <routine|standard|sensitive> --triggers <none|t1,t2> --rationale <text>
#             --human <sponsor> --receipt <src:ref> [--narrowed-scope <text>]
#   policy    I-NNN --human <sponsor|data-owner> --receipt <src:ref>
#             [--allowed <p1,p2>] [--prohibited <c1,c2>] [--redaction <text>] [--compliance <f1,f2>]
#   frame     I-NNN --human <sponsor> --wording <text> --receipt <src:ref>
#   repo      I-NNN --repository <path|url|none> --base-sha <40-hex|none>
#
# Registers
#   question add     I-NNN --class <blocking|non-blocking> --gate <1-6> --text <q>
#                    --answer-owner <capacity or person> --resolution-owner <lead role> --due <trigger>
#   question answer  I-NNN Q-NNN --answer <verbatim> --human <name> --receipt <src:ref>
#   question reopen  I-NNN Q-NNN --reason <why> --evidence <what changed> --human <answer owner or sponsor> --receipt <src:ref>
#   assumption add   I-NNN --text <assumption> --validation-owner <owner>
#   assumption close I-NNN A-NNN --state <validated|invalidated> --human <name> --receipt <src:ref>
#   risk accept      I-NNN RISK-NNN --human <name> --capacity <capacity> --wording <text> --receipt <src:ref>
#   specialist require I-NNN --area <area> --required-by <law|policy|owner>
#   specialist record  I-NNN --area <area> --human <specialist> --receipt <src:ref>
#
# Decisions
#   propose  I-NNN DEC-NNN
#   decide   I-NNN DEC-NNN --option "<Option A - name|Defer/status quo>" --human <name> --capacity <owner>
#            --wording <human decision> --reason <text> --hash <sha256:..> --consequences <text> --receipt <src:ref>
#   decision-supersede I-NNN DEC-NNN --by DEC-NNN --human <name> --capacity <owner> --reason <text> --receipt <src:ref>
#
# Baselines and gates
#   freeze      I-NNN <requirements|design|delivery|handoff>
#   transition  I-NNN <status> --evidence <text> [--human <n> --wording <t> --receipt <src:ref>] [--question Q-NNN]
#   unblock     I-NNN --evidence <text>
#   approve     I-NNN <type> <vNNN> --hash <sha256:..> --human <name> --capacities <c1,c2>
#               --wording <text> --consequences "<capacity>: <summary>; <capacity>: <summary>" --receipt <src:ref>
#   invalidate  I-NNN --from-gate <1-6> --impact <ID,ID> --reason <text> --human <name> --receipt <src:ref>
#   reject      I-NNN --route <status> --reason <text> --source <execution reference citing the exported commit or hash>
#
# State-changing commands take .discovery/.pex.lock and edit a working copy of
# MANIFEST.md that replaces the real file only when the command succeeds.
#   check-drift I-NNN [--repo <path>]
#   export      I-NNN
#   map         I-NNN TASK-NNN
#   verify-bundle I-NNN <type> <vNNN>
#   trace       I-NNN --stage <requirements|design|delivery|handoff>
# END USAGE

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
. "$HERE/lib.sh"

case "${1:-}" in ""|-h|--help|help) pex_usage "$0" ;; esac

PEX_ROOT_DIR="$(pex_find_root)"
DISC="$PEX_ROOT_DIR/.discovery"
PEX_CONFIG="$DISC/pex.config"
export PEX_CONFIG
TEMPLATES="$DISC/_toolkit/templates/initiative"

CAPACITIES="sponsor product-owner architect data-owner risk-owner delivery-rep"
TRIGGERS="identity payment regulated-data employee-data customer-data contractual compliance safety irreversible-migration high-scale security-privacy"
TYPES="requirements design delivery handoff"
# Project config keys that decide which receipts, providers and content are
# admissible. Their digest is recorded when an initiative's policy is confirmed;
# decisions, risk acceptances, approvals and export refuse if it later changes.
POLICY_KEYS="allowed_providers prohibited_content prohibited_patterns compliance_frameworks receipt_sources supersession_authority"

# --- options -----------------------------------------------------------------------
POS=()
parse_opts() {
  local name
  POS=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --*)
        name="$(printf '%s' "${1#--}" | tr '-' '_')"
        case "$name" in ""|*[!a-z_]*) pex_die "invalid option $1" ;; esac
        [ $# -ge 2 ] || pex_die "$1 needs a value"
        printf -v "OPT_$name" '%s' "$2"
        shift 2 ;;
      *) POS+=("$1"); shift ;;
    esac
  done
}
opt() { eval "printf '%s' \"\${OPT_$1:-}\""; }
need() {
  local o
  for o in "$@"; do
    [ -n "$(opt "$o")" ] || pex_refuse "--$(printf '%s' "$o" | tr '_' '-') is required"
  done
}
pos() { eval "printf '%s' \"\${POS[$1]:-}\""; }

# --- initiative access ----------------------------------------------------------------
ID=""; IDIR=""; MAN=""; MAN_REAL=""; WORK=""; MUTATING=0
load() {
  printf '%s' "$1" | grep -qE '^I-[0-9]{3,}$' || pex_die "initiative id must look like I-001 (got '$1')"
  ID="$1"; IDIR="$DISC/$1"; MAN_REAL="$IDIR/MANIFEST.md"; MAN="$MAN_REAL"
  [ -f "$MAN_REAL" ] || pex_die "no initiative $ID (missing $MAN_REAL)"
  if [ "$MUTATING" = 1 ]; then
    WORK="$IDIR/.MANIFEST.md.work"
    cp "$MAN_REAL" "$WORK"
    MAN="$WORK"
  fi
}
status_now() { pex_field "$MAN" Status; }
terminal() { case "$(status_now)" in cancelled|superseded) return 0 ;; esac; return 1; }

capacity_human() { pex_cell "$(pex_row_by_id "$MAN" Capacities "$1")" 2; }
holds() { # human capacity
  local h
  h="$(capacity_human "$2")"
  [ -n "$h" ] && [ "$h" = "$1" ]
}
require_holds() { # human capacity [why]
  holds "$1" "$2" || pex_refuse "'$1' is not the recorded $2${3:+ ($3)}. Record authority first with: pex.sh capacity $ID --capacity $2 ... — an agent cannot appoint anyone, itself included."
}
human_for() {
  local h
  h="$(capacity_human "$1")"
  if [ -n "$h" ]; then printf 'human:%s (%s)' "$h" "$1"; else printf 'human:unassigned (%s)' "$1"; fi
}

check_receipt() { # src:ref
  local src ref allowed
  case "$1" in *:*) ;; *) pex_refuse "receipt '$1' must be <source>:<reference>" ;; esac
  src="${1%%:*}"; ref="${1#*:}"
  [ -n "$src" ] && [ -n "$ref" ] || pex_refuse "receipt '$1' has an empty source or reference"
  case "$src" in
    agent|agents|artifact|research|transcript|tool|model|assistant)
      pex_refuse "'$src' is never a receipt: only a direct human response in the current interaction or a configured human-controlled system counts" ;;
  esac
  allowed="$(pex_config receipt_sources user-turn)"
  case ",$allowed," in
    *",$src,"*) ;;
    *) pex_refuse "receipt source '$src' is not configured as a direct-human source (receipt_sources=$allowed)" ;;
  esac
}

open_blocking_upto() { # gate → space-separated open blocking Q ids with gate <= N
  pex_table_rows "$MAN" Questions | awk -F'|' -v g="$1" '
    function t(s) { gsub(/^ +| +$/, "", s); return s }
    t($3) == "blocking" && t($9) == "open" && t($4) + 0 <= g { printf "%s ", t($2) }'
}
require_no_blocking() { # gate
  local q
  q="$(open_blocking_upto "$1")"
  [ -z "$q" ] || pex_refuse "blocking question(s) still open for gate <= $1: ${q}— answer them (pex.sh question answer) or keep the initiative blocked; they are never relabeled non-blocking to reduce friction"
}

status_owner() {
  case "$1" in
    intake|blocked:stakeholder|ready|ready-with-accepted-risks|handoff-rejected|cancelled|superseded) printf 'lead' ;;
    discovery|requirements-rework) printf 'business-analyst' ;;
    requirements-review|readiness-review) printf 'independent-challenger' ;;
    requirements-approved|options-rework|designing|design-rework) printf 'system-designer' ;;
    design-review) printf 'architecture-reviewer' ;;
    design-approved|slicing|readiness-rework) printf 'delivery-slicer' ;;
    requirements-approval|delivery-approval|handoff-approval) human_for product-owner ;;
    design-approval) human_for architect ;;
    options-review)
      # One accountable owner per status: a single decision owner, or the lead
      # coordinating several owners, each of whom still decides their own DEC.
      local o n=0 out=""
      for o in $(proposed_owners); do n=$((n + 1)); out="$out${out:+; }$(human_for "$o")"; done
      if [ "$n" -eq 1 ]; then printf '%s' "$out"
      else printf 'lead (coordinating decisions owned by %s)' "${out:-nobody: none proposed}"; fi ;;
    *) pex_die "unknown status '$1'" ;;
  esac
}

set_status() { # new-status evidence
  local from owner
  from="$(status_now)"
  owner="$(status_owner "$1")"
  pex_set_field "$MAN" Status "$1"
  pex_set_field "$MAN" Current-owner "$owner"
  pex_set_field "$MAN" Latest-handoff "$(pex_clean "$2") → next: $owner"
  pex_table_append "$MAN" "Transition log" "| $(pex_now) | $from | $1 | $(pex_clean "$owner") | $(pex_clean "$2") |"
}

next_row_id() { # section prefix → next PREFIX-NNN
  local n
  n="$(pex_table_rows "$MAN" "$1" | awk -F'|' -v p="$2" '{ k = $2; gsub(/ /, "", k); if (index(k, p "-") == 1) { v = substr(k, length(p) + 2) + 0; if (v > m) m = v } } END { print m + 0 }')"
  printf '%s-%03d' "$2" $((n + 1))
}

in_list() { # word list...
  local w="$1" x
  shift
  for x in "$@"; do [ "$x" = "$w" ] && return 0; done
  return 1
}

# --- baselines -----------------------------------------------------------------------
bl_row() { pex_row_by_id "$MAN" Baselines "$1/$2"; }
bl_hash() { pex_cell "$(bl_row "$1" "$2")" 4; }
bl_state() { pex_cell "$(bl_row "$1" "$2")" 5; }
current_ver() { pex_field "$MAN" "Current-$1"; }
current_state() {
  local v
  v="$(current_ver "$1")"
  if [ "$v" = "none" ]; then printf 'none'; else bl_state "$1" "$v"; fi
}
require_current_approved() { # type
  [ "$(current_state "$1")" = "approved" ] || pex_refuse "no current approved $1 baseline (Current-$1: $(current_ver "$1"), state: $(current_state "$1"))"
}
latest_ver() { # type → latest vNNN recorded in MANIFEST.md, or empty (unrecorded bundle directories are ignored)
  pex_table_rows "$MAN" Baselines | awk -F'|' -v t="$1" '{ a = $3; v = $4; gsub(/ /, "", a); gsub(/ /, "", v); if (a == t) print v }' | LC_ALL=C sort | tail -1
  return 0
}
artifacts() { printf '%s/baselines/%s/%s/artifacts' "$IDIR" "$1" "$2"; }
current_artifacts() { artifacts "$1" "$(current_ver "$1")"; }
ref_of() { printf '%s %s' "$(current_ver "$1")" "$(bl_hash "$1" "$(current_ver "$1")")"; }

verify_bundle() { # type ver → refuse on any mismatch
  local bdir recorded actual rows row path want got listed
  bdir="$IDIR/baselines/$1/$2"
  [ -f "$bdir/MANIFEST.md" ] || pex_refuse "no frozen bundle at $bdir"
  recorded="$(bl_hash "$1" "$2")"
  [ -n "$recorded" ] || pex_refuse "bundle $1/$2 is not recorded in MANIFEST.md"
  actual="sha256:$(pex_sha256 "$bdir/MANIFEST.md")"
  [ "$recorded" = "$actual" ] || pex_refuse "bundle $1/$2 manifest hash $actual differs from the recorded $recorded — a frozen baseline changed"
  rows="$(awk '/^\| artifacts\// { print }' "$bdir/MANIFEST.md")"
  listed="$(printf '%s\n' "$rows" | awk -F'|' '{ p = $2; gsub(/ /, "", p); print p }' | LC_ALL=C sort)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    path="$(pex_cell "$row" 1)"; want="$(pex_cell "$row" 2)"
    [ -f "$bdir/$path" ] || pex_refuse "bundle $1/$2 is missing $path"
    got="$(pex_sha256 "$bdir/$path")"
    [ "$got" = "$want" ] || pex_refuse "bundle $1/$2 file $path changed after freezing"
  done <<EOF
$rows
EOF
  [ "$(cd "$bdir" && find artifacts -type f | LC_ALL=C sort)" = "$listed" ] || pex_refuse "bundle $1/$2 contains files that are not in its manifest"
}

# --- reviews --------------------------------------------------------------------------
REVIEW_FILE=""; REVIEW_VERDICT=""
review_check() { # gate candidate-hash verdict-regex role
  local f earlier e fid closed newids bad row rk
  f="$(ls "$IDIR/reviews/$1"-[0-9][0-9][0-9].md 2>/dev/null | LC_ALL=C sort | tail -1)"
  [ -n "$f" ] || pex_refuse "no $1 review on record in reviews/ — an independent review in a fresh context must come first"
  if grep -q '{{' "$f"; then pex_refuse "$f still has unresolved placeholders"; fi
  [ "$(pex_field "$f" Candidate-hash)" = "$2" ] || pex_refuse "latest $1 review $(basename "$f") reviewed $(pex_field "$f" Candidate-hash), not the current candidate $2"
  [ "$(pex_field "$f" Reviewer-role)" = "$4" ] || pex_refuse "$(basename "$f") Reviewer-role must be $4 (author and challenger are separate roles)"
  [ "$(pex_field "$f" Fresh-context)" = "yes" ] || pex_refuse "$(basename "$f") does not record Fresh-context: yes"
  REVIEW_VERDICT="$(pex_field "$f" Verdict)"
  REVIEW_FILE="$f"
  printf '%s\n' "$REVIEW_VERDICT" | grep -qxE "$3" || pex_refuse "latest $1 review verdict is '$REVIEW_VERDICT' (needed: $3)"
  bad="$(pex_table_rows "$f" "Closure of earlier findings" | awk -F'|' '{ k = $2; gsub(/ /, "", k); c = $4; gsub(/^ +| +$/, "", c); if (k != "" && c !~ /^(fixed|withdrawn|disputed|accepted-risk)$/) printf "%s=%s ", k, (c == "" ? "empty" : c) }')"
  [ -z "$bad" ] || pex_refuse "$(basename "$f") closes findings with an unknown closure (${bad% }); use fixed, withdrawn, disputed or accepted-risk"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    [ "$(pex_cell "$row" 3)" = "accepted-risk" ] || continue
    rk="$(pex_cell "$row" 4 | grep -oE 'RISK-[0-9]{3,}' | head -1)"
    [ -n "$rk" ] && [ "$(pex_cell "$(pex_row_by_id "$MAN" Risks "$rk")" 3)" = "accepted" ] \
      || pex_refuse "$(basename "$f") closes $(pex_cell "$row" 1) as accepted-risk, but its note cites no RISK-NNN that a human accepted (pex.sh risk accept)"
  done <<EOF
$(pex_table_rows "$f" "Closure of earlier findings")
EOF
  closed="$(pex_table_rows "$f" "Closure of earlier findings" | awk -F'|' '{ k = $2; gsub(/ /, "", k); print k }')"
  newids="$(grep -oE '^### F-[0-9]{3,}' "$f" | sed 's/^### //' || true)"
  earlier="$(ls "$IDIR/reviews/$1"-[0-9][0-9][0-9].md | LC_ALL=C sort | sed '$d')"
  for e in $earlier; do
    for fid in $(grep -oE '^### F-[0-9]{3,}' "$e" | sed 's/^### //' || true); do
      printf '%s\n' "$closed" | grep -qxF "$fid" || pex_refuse "finding $fid from $(basename "$e") is not closed by number in $(basename "$f")"
      if printf '%s\n' "$newids" | grep -qxF "$fid"; then pex_refuse "$(basename "$f") reuses finding number $fid from an earlier pass"; fi
    done
  done
}

# --- authority, policy and risk helpers ------------------------------------------------------
require_owner() { # owner-cell human what — a capacity must be held; a named person must match exactly
  if in_list "$1" $CAPACITIES; then
    require_holds "$2" "$1" "$3"
  else
    [ "$(pex_clean "$1")" = "$(pex_clean "$2")" ] || pex_refuse "'$2' is not $1, the recorded $3"
  fi
}

proposed_owners() { # → owner capacities of proposed (undecided) decisions
  pex_table_rows "$MAN" Decisions | awk -F'|' 'function t(s) { gsub(/^ +| +$/, "", s); return s } t($5) == "proposed" { print t($4) }' | LC_ALL=C sort -u
}

policy_digest() {
  local k tmp d
  tmp="$(mktemp "${TMPDIR:-/tmp}/pex-policy.XXXXXX")"
  for k in $POLICY_KEYS; do printf '%s=%s\n' "$k" "$(pex_config "$k" "")"; done > "$tmp"
  d="$(pex_sha256 "$tmp")"
  rm -f "$tmp"
  printf 'sha256:%s' "$d"
}
require_policy_current() {
  local rec
  rec="$(pex_field "$MAN" Policy-config-digest)"
  [ -n "$rec" ] && [ "$rec" != "none" ] || pex_refuse "the data handling policy for $ID is not confirmed (pex.sh policy)"
  [ "$rec" = "$(policy_digest)" ] || pex_refuse "admissibility settings in .discovery/pex.config ($POLICY_KEYS) changed since $ID's data handling policy was confirmed; the sponsor or data-owner re-confirms it first (pex.sh policy $ID ...)"
}

# Profile and policy belong to Gate 1. Once a requirements candidate is under
# review or approved, changing them is a material change: reopen Gate 1 first.
require_gate1_open() { # what
  local st
  st="$(status_now)"
  [ "$st" != "blocked:stakeholder" ] || st="$(pex_field "$MAN" Blocked-from-status)"
  case "$st" in
    intake|discovery|requirements-rework) ;;
    *) pex_refuse "changing the $1 at $st is a material change; the authorized human reopens Gate 1 first (pex.sh invalidate $ID --from-gate 1 ...)" ;;
  esac
  [ "$(current_state requirements)" != "approved" ] || pex_refuse "changing the $1 while requirements are approved is a material change; reopen Gate 1 first (pex.sh invalidate $ID --from-gate 1 ...)"
}

risk_scope() { # → artifact dirs of the latest recorded candidates and current baselines, one per line
  local t v
  for t in $TYPES; do
    v="$(latest_ver "$t")"
    [ -z "$v" ] || printf '%s\n' "$(artifacts "$t" "$v")"
    v="$(current_ver "$t")"
    [ "$v" = "none" ] || [ "$v" = "$(latest_ver "$t")" ] || printf '%s\n' "$(artifacts "$t" "$v")"
  done
}
risk_field() { # rid field dirs... → first value of that field on the RISK node
  local rid="$1" k="$2"
  shift 2
  find "$@" -type f -name '*.md' -exec awk -f "$PEX_NODES_AWK" {} + | awk -F'\t' -v r="$rid" -v k="$k" '$1 == "FIELD" && $2 == r && $3 == k { print $4; exit }'
}
risk_digest() { # rid dirs... → sha256 of the RISK node's fields, empty when it is defined nowhere
  local rid="$1" tmp d=""
  shift
  tmp="$(mktemp "${TMPDIR:-/tmp}/pex-risk.XXXXXX")"
  find "$@" -type f -name '*.md' -exec awk -f "$PEX_NODES_AWK" {} + | awk -F'\t' -v r="$rid" '$1 == "FIELD" && $2 == r { print $3 "\t" $4 }' | LC_ALL=C sort -u > "$tmp"
  [ ! -s "$tmp" ] || d="sha256:$(pex_sha256 "$tmp")"
  rm -f "$tmp"
  printf '%s' "$d"
}

owning_gate_of() { # id → lowest recorded owning gate; empty when the id exists nowhere in the initiative
  local row
  case "$1" in
    DEC-*)
      row="$(pex_row_by_id "$MAN" Decisions "$1")"
      if [ -n "$row" ]; then pex_cell "$row" 2; return 0; fi ;;
  esac
  find "$IDIR/drafts" "$IDIR/decisions" "$IDIR/baselines" -type f -name '*.md' -exec awk -f "$PEX_NODES_AWK" {} + 2>/dev/null | awk -F'\t' -v id="$1" '
    $1 == "NODE" && $2 == id { seen = 1 }
    $1 == "FIELD" && $2 == id && $3 == "Owning-gate" && $4 ~ /^[1-6]$/ { if (!m || $4 + 0 < m) m = $4 + 0 }
    END {
      if (m) { print m; exit }
      if (!seen) exit
      p = id; sub(/-.*/, "", p)
      d["OUTCOME"] = 2; d["BR"] = 2; d["FR"] = 2; d["NFR"] = 2; d["CON"] = 2; d["RISK"] = 2; d["VER"] = 2
      d["DEC"] = 3; d["ADR"] = 4; d["SLICE"] = 5; d["TASK"] = 6
      print d[p]
    }'
}

coverage_summary() { # type ver hash → trace counts over the current approved baselines up to that type
  local t out dirs=()
  for t in $TYPES; do
    [ "$(current_ver "$t")" = "none" ] || dirs+=("$(current_artifacts "$t")")
    [ "$t" != "$1" ] || break
  done
  out="$(bash "$HERE/trace.sh" --stage "$1" ${dirs[@]+"${dirs[@]}"} 2>/dev/null | grep '^trace: ok' | tail -1 | sed 's/^trace: ok[^a-z]*//')" || true
  printf '%s %s %s: %s' "$1" "$2" "$3" "${out:-trace did not pass}"
}

# --- gate 1 ------------------------------------------------------------------------------
require_gate1() {
  [ "$(pex_field "$MAN" Profile)" != "unset" ] || pex_refuse "Gate 1 incomplete: no profile recorded (pex.sh profile)"
  [ "$(pex_field "$MAN" Policy-receipt)" != "none" ] || pex_refuse "Gate 1 incomplete: the data handling policy is not confirmed by a human (pex.sh policy)"
  [ "$(pex_field "$MAN" Framing-receipt)" != "none" ] || pex_refuse "Gate 1 incomplete: the sponsor has not confirmed the problem is worth discovery (pex.sh frame)"
  [ -n "$(capacity_human sponsor)" ] || pex_refuse "Gate 1 incomplete: no human sponsor recorded"
  [ -n "$(capacity_human product-owner)" ] || pex_refuse "Gate 1 incomplete: no human product-owner recorded"
}

require_specialists() {
  local missing
  missing="$(pex_table_rows "$MAN" "Specialist consultations" | awk -F'|' 'function t(s){gsub(/^ +| +$/,"",s);return s} t($5)=="none"||t($5)==""{printf "%s ", t($2)}')"
  [ -z "$missing" ] || pex_refuse "required human specialist consultation not recorded for: $missing(pex.sh specialist record)"
}

require_sensitive_owners() {
  [ "$(pex_field "$MAN" Profile)" = "sensitive" ] || return 0
  local c
  for c in sponsor product-owner data-owner risk-owner; do
    [ -n "$(capacity_human "$c")" ] || pex_refuse "sensitive initiative has no named accountable $c; it stays blocked:stakeholder until the authorized human is recorded — no agent or requester may substitute"
  done
  require_specialists
}

# --- verification wrappers ----------------------------------------------------------------
run() { # label, command...
  local label="$1"
  shift
  "$@" || pex_refuse "$label failed (see output above)"
}

verify_requirements_candidate() { # ver
  run "verify-requirements" bash "$HERE/verify-requirements.sh" "$(artifacts requirements "$1")" --profile "$(pex_field "$MAN" Profile)"
}
verify_design_candidate() { # ver
  run "verify-design" bash "$HERE/verify-design.sh" --design "$(artifacts design "$1")" \
    --requirements "$(current_artifacts requirements)" --profile "$(pex_field "$MAN" Profile)" \
    --diagram-format "$(pex_config diagram_format mermaid)"
}
verify_delivery_candidate() { # ver
  run "verify-handoff --delivery" bash "$HERE/verify-handoff.sh" --delivery "$(artifacts delivery "$1")" \
    --with "$(current_artifacts requirements)" --with "$(current_artifacts design)" \
    --wip "$(pex_config wip_active_slices 1)"
}
verify_handoff_candidate() { # ver
  run "verify-handoff --handoff" bash "$HERE/verify-handoff.sh" --handoff "$(artifacts handoff "$1")" \
    --with "$(current_artifacts requirements)" --with "$(current_artifacts design)" --with "$(current_artifacts delivery)" \
    --max-ac "$(pex_config max_acceptance_criteria 7)" \
    --expect-requirements "$(ref_of requirements)" --expect-design "$(ref_of design)" \
    --expect-delivery "$(ref_of delivery)" --expect-toolkit-version "$(pex_field "$MAN" Agent-toolkit-version)"
}

packet_value() { # ver key
  pex_section_field "$(artifacts handoff "$1")/07-execution-handoff.md" Packet "$2"
}

drift_check() { # ver [repo-override] → 0 in sync, 1 drift (prints why)
  local repo base head
  repo="${2:-$(packet_value "$1" Repository)}"
  base="$(packet_value "$1" Base-sha)"
  case "$base" in none) printf 'pex: no base SHA (new repository); nothing to drift from\n'; return 0 ;; esac
  case "$repo" in /*|./*|../*) ;; *) repo="$PEX_ROOT_DIR/$repo" ;; esac
  [ -d "$repo" ] || { printf 'pex: execution repository %s is not reachable from here; drift cannot be checked\n' "$repo"; return 1; }
  head="$(git -C "$repo" rev-parse HEAD 2>/dev/null)" || { printf 'pex: %s is not a git repository\n' "$repo"; return 1; }
  if [ "$head" = "$base" ]; then
    printf 'pex: execution repository HEAD matches packet Base-sha %s\n' "$base"
    return 0
  fi
  printf 'pex: DRIFT — execution repository HEAD %s differs from packet Base-sha %s\n' "$head" "$base"
  printf 'pex: changed paths since the base:\n'
  local paths
  if paths="$(git -C "$repo" diff --name-only "$base" "$head" 2>/dev/null)"; then
    printf '%s\n' "$paths" | sed 's/^/  /'
  else
    printf '  (base commit not found in this repository)\n'
  fi
  return 1
}

# ================================================================================================
# commands
# ================================================================================================

cmd_new() {
  local title n next dir f
  title="$(pos 0)"
  [ -n "$title" ] || pex_die 'usage: pex.sh new "<title>"'
  [ -d "$TEMPLATES" ] || pex_die "missing initiative templates at $TEMPLATES (re-run bin/init.sh)"
  n="$(ls -d "$DISC"/I-[0-9][0-9][0-9]* 2>/dev/null | sed 's/.*I-//' | sort -n | tail -1)"
  next="$(printf 'I-%03d' $((10#${n:-0} + 1)))"
  dir="$DISC/$next"
  mkdir -p "$dir/drafts/adr" "$dir/decisions" "$dir/evidence" "$dir/reviews" \
    "$dir/baselines/requirements" "$dir/baselines/design" "$dir/baselines/delivery" "$dir/baselines/handoff"
  for f in 00-brief 01-stakeholders 02-requirements 04-system-design 05-data-and-risk 06-delivery-map 07-execution-handoff; do
    cp "$TEMPLATES/$f.md" "$dir/drafts/$f.md"
  done
  cp "$TEMPLATES/03-options-and-decisions.md" "$dir/drafts/03-options.md"
  PEX_ID="$next" PEX_TITLE="$(pex_clean "$title")" PEX_CREATED="$(pex_now)" \
  PEX_AP="$(pex_config allowed_providers unset)" PEX_PC="$(pex_config prohibited_content unset)" \
  PEX_RR="$(pex_config redaction_rule unset)" PEX_CF="$(pex_config compliance_frameworks none)" \
  PEX_TKV="$(pex_config agent_toolkit_version unknown)" PEX_TKC="$(pex_config agent_toolkit_commit unknown)" \
  awk '{
    gsub(/__INITIATIVE_ID__/, ENVIRON["PEX_ID"]); gsub(/__CREATED__/, ENVIRON["PEX_CREATED"])
    gsub(/__ALLOWED_PROVIDERS__/, ENVIRON["PEX_AP"]); gsub(/__PROHIBITED_CONTENT__/, ENVIRON["PEX_PC"])
    gsub(/__COMPLIANCE_FRAMEWORKS__/, ENVIRON["PEX_CF"]); gsub(/__AGENT_TOOLKIT_VERSION__/, ENVIRON["PEX_TKV"])
    gsub(/__AGENT_TOOLKIT_COMMIT__/, ENVIRON["PEX_TKC"])
    if (index($0, "__TITLE__")) { i = index($0, "__TITLE__"); $0 = substr($0, 1, i - 1) ENVIRON["PEX_TITLE"] substr($0, i + 9) }
    if (index($0, "__REDACTION_RULE__")) { i = index($0, "__REDACTION_RULE__"); $0 = substr($0, 1, i - 1) ENVIRON["PEX_RR"] substr($0, i + 18) }
    print
  }' "$TEMPLATES/MANIFEST.md" > "$dir/MANIFEST.md"
  pex_ok "created $next at .discovery/$next (status intake, owner lead)"
  printf '%s\n' "$next"
}

cmd_status() {
  local t q
  load "$(pos 0)"
  printf '%s — %s\n' "$ID" "$(pex_field "$MAN" Title)"
  printf '  Status:          %s\n' "$(status_now)"
  printf '  Current owner:   %s\n' "$(pex_field "$MAN" Current-owner)"
  printf '  Latest handoff:  %s\n' "$(pex_field "$MAN" Latest-handoff)"
  printf '  Profile:         %s (triggers: %s)\n' "$(pex_field "$MAN" Profile)" "$(pex_field "$MAN" Profile-triggers)"
  [ "$(status_now)" = "blocked:stakeholder" ] && printf '  Blocked on:      %s (from %s)\n' "$(pex_field "$MAN" Blocked-on)" "$(pex_field "$MAN" Blocked-from-status)"
  for t in $TYPES; do
    printf '  %-16s %s (%s)\n' "$t:" "$(current_ver "$t")" "$(current_state "$t")"
  done
  q="$(open_blocking_upto 6)"
  printf '  Open blocking:   %s\n' "${q:-none}"
  printf '  Coverage:        %s\n' "$(pex_field "$MAN" Coverage)"
}

cmd_capacity() {
  local cap
  load "$(pos 0)"
  need capacity human basis wording receipt
  cap="$(opt capacity)"
  in_list "$cap" $CAPACITIES || pex_refuse "unknown capacity '$cap' ($CAPACITIES)"
  check_receipt "$(opt receipt)"
  if [ -n "$(capacity_human "$cap")" ]; then
    [ "$(opt replace)" = "yes" ] || pex_refuse "$cap is already held by $(capacity_human "$cap"); pass --replace yes with a receipt to reassign"
    pex_table_set_cell "$MAN" Capacities "$cap" 2 "$(pex_clean "$(opt human)")"
    pex_table_set_cell "$MAN" Capacities "$cap" 3 "$(pex_clean "$(opt basis)")"
    pex_table_set_cell "$MAN" Capacities "$cap" 4 "$(pex_clean "$(opt wording)")"
    pex_table_set_cell "$MAN" Capacities "$cap" 5 "$(pex_clean "$(opt receipt)")"
  else
    pex_table_append "$MAN" Capacities "| $cap | $(pex_clean "$(opt human)") | $(pex_clean "$(opt basis)") | $(pex_clean "$(opt wording)") | $(pex_clean "$(opt receipt)") |"
  fi
  pex_ok "$(opt human) recorded as $cap for $ID"
}

cmd_profile() {
  local p trig t prev
  load "$(pos 0)"
  need profile triggers rationale human receipt
  p="$(opt profile)"; trig="$(opt triggers)"
  in_list "$p" routine standard sensitive || pex_refuse "profile must be routine, standard or sensitive"
  require_holds "$(opt human)" sponsor "the sponsor records the final profile"
  check_receipt "$(opt receipt)"
  if [ "$trig" != "none" ]; then
    for t in $(printf '%s' "$trig" | tr ',' ' '); do
      in_list "$t" $TRIGGERS || pex_refuse "unknown sensitive trigger '$t' ($TRIGGERS)"
    done
    [ "$p" = "sensitive" ] || pex_refuse "objective sensitive triggers ($trig) set a floor: the profile cannot be $p while they remain. Narrow scope to remove the trigger, then record triggers none."
  fi
  prev="$(pex_field "$MAN" Profile)"
  if [ "$prev" = "sensitive" ] && [ "$p" != "sensitive" ]; then
    need narrowed_scope
  fi
  if [ "$prev" != "unset" ] && { [ "$p" != "$prev" ] || [ "$(pex_clean "$trig")" != "$(pex_field "$MAN" Profile-triggers)" ]; }; then
    require_gate1_open profile
  fi
  pex_set_field "$MAN" Profile "$p"
  pex_set_field "$MAN" Profile-triggers "$(pex_clean "$trig")"
  pex_set_field "$MAN" Profile-rationale "$(pex_clean "$(opt rationale)")${OPT_narrowed_scope:+ (narrowed scope: $(pex_clean "$OPT_narrowed_scope"))}"
  pex_set_field "$MAN" Profile-receipt "$(pex_clean "$(opt human)") | $(pex_clean "$(opt receipt)")"
  pex_ok "profile $p recorded for $ID"
}

list_subset() { # a,b  c,d → 0 when every item of $1 is in $2
  awk -v a="$1" -v b="$2" 'BEGIN { n = split(b, B, ","); for (i = 1; i <= n; i++) { gsub(/^ +| +$/, "", B[i]); s[B[i]] = 1 }
    m = split(a, A, ","); for (i = 1; i <= m; i++) { gsub(/^ +| +$/, "", A[i]); if (A[i] != "" && !(A[i] in s)) { print A[i]; bad = 1 } } exit bad }'
}

cmd_policy() {
  local h cfg_ap cfg_pc cfg_cf ap pc cf missing
  load "$(pos 0)"
  need human receipt
  h="$(opt human)"
  holds "$h" sponsor || holds "$h" data-owner || pex_refuse "'$h' is neither the recorded sponsor nor data-owner"
  check_receipt "$(opt receipt)"
  cfg_ap="$(pex_config allowed_providers unset)"; cfg_pc="$(pex_config prohibited_content unset)"; cfg_cf="$(pex_config compliance_frameworks none)"
  ap="${OPT_allowed:-$(pex_field "$MAN" Allowed-providers)}"
  pc="${OPT_prohibited:-$(pex_field "$MAN" Prohibited-content)}"
  cf="${OPT_compliance:-$(pex_field "$MAN" Compliance-frameworks)}"
  [ "$ap" != "unset" ] && [ "$pc" != "unset" ] || pex_refuse "allowed providers and prohibited content must be explicit (project config leaves them unset)"
  if [ "$cfg_ap" != "unset" ]; then
    missing="$(list_subset "$ap" "$cfg_ap")" || pex_refuse "an initiative may only narrow the project's allowed providers; not allowed by project config: $(printf '%s' "$missing" | tr '\n' ' ')"
  fi
  if [ "$cfg_pc" != "unset" ]; then
    missing="$(list_subset "$cfg_pc" "$pc")" || pex_refuse "an initiative may not drop project-prohibited content: $(printf '%s' "$missing" | tr '\n' ' ')"
  fi
  if [ "$cfg_cf" != "none" ]; then
    missing="$(list_subset "$cfg_cf" "$cf")" || pex_refuse "project-default compliance frameworks cannot be removed per initiative: $(printf '%s' "$missing" | tr '\n' ' ')"
  fi
  if [ "$(pex_field "$MAN" Policy-receipt)" != "none" ]; then
    if [ "$(pex_clean "$ap")" != "$(pex_field "$MAN" Allowed-providers)" ] || [ "$(pex_clean "$pc")" != "$(pex_field "$MAN" Prohibited-content)" ] \
       || [ "$(pex_clean "$cf")" != "$(pex_field "$MAN" Compliance-frameworks)" ] \
       || { [ -n "$(opt redaction)" ] && [ "$(pex_clean "$(opt redaction)")" != "$(pex_field "$MAN" Redaction-rule)" ]; }; then
      require_gate1_open "data handling policy"
    fi
  fi
  pex_set_field "$MAN" Allowed-providers "$(pex_clean "$ap")"
  pex_set_field "$MAN" Prohibited-content "$(pex_clean "$pc")"
  [ -n "$(opt redaction)" ] && pex_set_field "$MAN" Redaction-rule "$(pex_clean "$(opt redaction)")"
  pex_set_field "$MAN" Compliance-frameworks "$(pex_clean "$cf")"
  pex_set_field "$MAN" Policy-receipt "$(pex_clean "$h") | $(pex_clean "$(opt receipt)")"
  pex_set_field "$MAN" Policy-config-digest "$(policy_digest)"
  pex_ok "data handling policy confirmed for $ID"
}

cmd_frame() {
  load "$(pos 0)"
  need human wording receipt
  require_holds "$(opt human)" sponsor "only the sponsor confirms the problem is worth discovery"
  check_receipt "$(opt receipt)"
  pex_set_field "$MAN" Framing-receipt "$(pex_clean "$(opt human)") | $(pex_clean "$(opt wording)") | $(pex_clean "$(opt receipt)")"
  pex_ok "framing confirmed by $(opt human)"
}

cmd_repo() {
  local repo sha path
  load "$(pos 0)"
  need repository base_sha
  repo="$(opt repository)"; sha="$(opt base_sha)"
  if [ "$sha" != "none" ]; then
    printf '%s' "$sha" | grep -qE '^[0-9a-f]{40}$' || pex_refuse "base SHA must be a full 40-hex commit or none"
    path="$repo"
    case "$path" in /*) ;; *) path="$PEX_ROOT_DIR/$path" ;; esac
    if [ -d "$path" ]; then
      git -C "$path" cat-file -e "$sha^{commit}" 2>/dev/null || pex_refuse "commit $sha does not exist in $repo"
    fi
  fi
  pex_set_field "$MAN" Execution-repository "$(pex_clean "$repo")"
  pex_set_field "$MAN" Base-sha "$sha"
  pex_ok "repository $repo at $sha recorded for $ID"
}

cmd_question() {
  local sub qid row cls gate
  sub="$(pos 0)"
  load "$(pos 1)"
  case "$sub" in
    add)
      need class gate text answer_owner resolution_owner due
      cls="$(opt class)"; gate="$(opt gate)"
      in_list "$cls" blocking non-blocking || pex_refuse "--class must be blocking or non-blocking"
      printf '%s' "$gate" | grep -qE '^[1-6]$' || pex_refuse "--gate must be 1..6"
      qid="$(next_row_id Questions Q)"
      pex_table_append "$MAN" Questions "| $qid | $cls | $gate | $(pex_clean "$(opt text)") | $(pex_clean "$(opt answer_owner)") | $(pex_clean "$(opt resolution_owner)") | $(pex_clean "$(opt due)") | open | — | none |"
      pex_ok "$qid ($cls, gate $gate) recorded"
      printf '%s\n' "$qid" ;;
    answer)
      qid="$(pos 2)"
      need answer human receipt
      row="$(pex_row_by_id "$MAN" Questions "$qid")"
      [ -n "$row" ] || pex_refuse "no question $qid"
      [ "$(pex_cell "$row" 8)" = "open" ] || pex_refuse "$qid is already $(pex_cell "$row" 8); a recorded answer is not asked again unless evidence changed (pex.sh question reopen)"
      check_receipt "$(opt receipt)"
      require_owner "$(pex_cell "$row" 5)" "$(opt human)" "answer owner of $qid"
      pex_table_set_cell "$MAN" Questions "$qid" 8 answered
      pex_table_set_cell "$MAN" Questions "$qid" 9 "$(pex_clean "$(opt answer)")"
      pex_table_set_cell "$MAN" Questions "$qid" 10 "$(pex_clean "$(opt human); $(opt receipt)")"
      pex_ok "$qid answered by $(opt human)" ;;
    reopen)
      qid="$(pos 2)"
      need reason evidence human receipt
      row="$(pex_row_by_id "$MAN" Questions "$qid")"
      [ -n "$row" ] || pex_refuse "no question $qid"
      [ "$(pex_cell "$row" 8)" = "answered" ] || pex_refuse "$qid is $(pex_cell "$row" 8); only an answered question is reopened"
      check_receipt "$(opt receipt)"
      holds "$(opt human)" sponsor || require_owner "$(pex_cell "$row" 5)" "$(opt human)" "answer owner of $qid (or the sponsor)"
      pex_table_set_cell "$MAN" Questions "$qid" 8 open
      pex_table_set_cell "$MAN" Questions "$qid" 9 "$(pex_clean "reopened: $(opt reason) (evidence: $(opt evidence)); earlier answer: $(pex_cell "$row" 9)")"
      pex_table_set_cell "$MAN" Questions "$qid" 10 "$(pex_clean "reopened by $(opt human); $(opt receipt); earlier: $(pex_cell "$row" 10)")"
      pex_ok "$qid reopened with the earlier answer preserved; as a $(pex_cell "$row" 2) question it holds gate $(pex_cell "$row" 3) and later again. If gate $(pex_cell "$row" 3) is already approved, the authorized human reopens it: pex.sh invalidate $ID --from-gate $(pex_cell "$row" 3) ..." ;;
    *) pex_die "usage: pex.sh question add|answer|reopen I-NNN ..." ;;
  esac
}

cmd_assumption() {
  local sub aid
  sub="$(pos 0)"
  load "$(pos 1)"
  case "$sub" in
    add)
      need text validation_owner
      aid="$(next_row_id Assumptions A)"
      pex_table_append "$MAN" Assumptions "| $aid | $(pex_clean "$(opt text)") | $(pex_clean "$(opt validation_owner)") | open |"
      pex_ok "$aid recorded"
      printf '%s\n' "$aid" ;;
    close)
      aid="$(pos 2)"
      need state human receipt
      in_list "$(opt state)" validated invalidated || pex_refuse "--state must be validated or invalidated"
      [ -n "$(pex_row_by_id "$MAN" Assumptions "$aid")" ] || pex_refuse "no assumption $aid"
      check_receipt "$(opt receipt)"
      require_owner "$(pex_cell "$(pex_row_by_id "$MAN" Assumptions "$aid")" 3)" "$(opt human)" "validation owner of $aid"
      pex_table_set_cell "$MAN" Assumptions "$aid" 4 "$(pex_clean "$(opt state) by $(opt human); $(opt receipt)")"
      pex_ok "$aid $(opt state)" ;;
    *) pex_die "usage: pex.sh assumption add|close I-NNN ..." ;;
  esac
}

cmd_risk() {
  local sub rid d n=0 digest owner scope=()
  sub="$(pos 0)"
  load "$(pos 1)"
  rid="$(pos 2)"
  [ "$sub" = "accept" ] || pex_die "usage: pex.sh risk accept I-NNN RISK-NNN ..."
  printf '%s' "$rid" | grep -qE '^RISK-[0-9]{3,}$' || pex_refuse "risk id must be RISK-NNN"
  need human capacity wording receipt
  require_holds "$(opt human)" "$(opt capacity)" "residual risk is accepted only by its named accountable human"
  check_receipt "$(opt receipt)"
  require_policy_current
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    scope+=("$d"); n=$((n + 1))
  done < <(risk_scope)
  digest=""
  [ "$n" -eq 0 ] || digest="$(risk_digest "$rid" "${scope[@]}")"
  [ -n "$digest" ] || pex_refuse "$rid is not defined in any frozen candidate or approved baseline; freeze it first so the owner accepts its exact wording"
  owner="$(risk_field "$rid" Acceptance-owner "${scope[@]}")"
  [ "$owner" = "$(opt capacity)" ] || pex_refuse "$rid names ${owner:-no} Acceptance-owner; it is accepted in that capacity, not as $(opt capacity)"
  if [ -n "$(pex_row_by_id "$MAN" Risks "$rid")" ]; then
    pex_table_set_cell "$MAN" Risks "$rid" 2 "$(opt capacity)"
    pex_table_set_cell "$MAN" Risks "$rid" 3 accepted
    pex_table_set_cell "$MAN" Risks "$rid" 4 "$(pex_clean "$(opt human)")"
    pex_table_set_cell "$MAN" Risks "$rid" 5 "$(pex_clean "$(opt wording)")"
    pex_table_set_cell "$MAN" Risks "$rid" 6 "$(pex_clean "$(opt receipt)")"
    pex_table_set_cell "$MAN" Risks "$rid" 7 "$digest"
  else
    pex_table_append "$MAN" Risks "| $rid | $(opt capacity) | accepted | $(pex_clean "$(opt human)") | $(pex_clean "$(opt wording)") | $(pex_clean "$(opt receipt)") | $digest |"
  fi
  pex_ok "$rid accepted by $(opt human) as $(opt capacity) (risk wording $digest)"
}

cmd_specialist() {
  local sub area
  sub="$(pos 0)"
  load "$(pos 1)"
  need area
  area="$(pex_clean "$(opt area)")"
  case "$sub" in
    require)
      need required_by
      in_list "$(opt required_by)" law policy owner || pex_refuse "--required-by must be law, policy or owner"
      [ -z "$(pex_row_by_id "$MAN" "Specialist consultations" "$area")" ] || pex_refuse "$area consultation already recorded"
      pex_table_append "$MAN" "Specialist consultations" "| $area | $(opt required_by) | — | none |"
      pex_ok "human $area specialist consultation is now required before approvals" ;;
    record)
      need human receipt
      [ -n "$(pex_row_by_id "$MAN" "Specialist consultations" "$area")" ] || pex_refuse "no required $area consultation; add it with specialist require"
      check_receipt "$(opt receipt)"
      pex_table_set_cell "$MAN" "Specialist consultations" "$area" 3 "$(pex_clean "$(opt human)")"
      pex_table_set_cell "$MAN" "Specialist consultations" "$area" 4 "$(pex_clean "$(opt receipt)")"
      pex_ok "$area consultation with $(opt human) recorded" ;;
    *) pex_die "usage: pex.sh specialist require|record I-NNN --area <area> ..." ;;
  esac
}

cmd_propose() {
  local dec f first gate owner sup hash
  load "$(pos 0)"
  dec="$(pos 1)"
  printf '%s' "$dec" | grep -qE '^DEC-[0-9]{3,}$' || pex_refuse "decision id must be DEC-NNN"
  f="$IDIR/decisions/$dec.md"
  [ -f "$f" ] || pex_refuse "no decision record at decisions/$dec.md"
  [ -z "$(pex_row_by_id "$MAN" Decisions "$dec")" ] || pex_refuse "$dec is already proposed; a proposed record is append-only — write a new DEC that supersedes it"
  terminal && pex_refuse "$ID is $(status_now)"
  first="$(pex_nodes "$f" | awk -F'\t' '$1 == "NODE" { print $2; exit }')"
  [ "$first" = "$dec" ] || pex_refuse "decisions/$dec.md must open with '## $dec - <decision>' (found '${first:-nothing}')"
  run "verify-design --decisions" bash "$HERE/verify-design.sh" --decisions "$f"
  gate="$(pex_nodes "$f" | awk -F'\t' '$1 == "FIELD" && $3 == "Owning-gate" { print $4; exit }')"
  owner="$(pex_nodes "$f" | awk -F'\t' '$1 == "FIELD" && $3 == "Owner" { print $4; exit }')"
  sup="$(pex_nodes "$f" | awk -F'\t' '$1 == "FIELD" && $3 == "Supersedes" { print $4; exit }')"
  in_list "$owner" $CAPACITIES || pex_refuse "$dec Owner must be one accountable capacity ($CAPACITIES), got '$owner'"
  if [ "$sup" != "none" ]; then
    [ -n "$(pex_row_by_id "$MAN" Decisions "$sup")" ] || pex_refuse "$dec supersedes $sup, which is not a recorded decision"
  fi
  hash="$(proposal_digest "$f")"
  chmod a-w "$f"
  pex_table_append "$MAN" Decisions "| $dec | $gate | $owner | proposed | $hash | none |"
  pex_ok "$dec proposed (owner $owner, gate $gate); proposal hash $hash — the human decision field stays empty until $(human_for "$owner") answers"
  printf '%s\n' "$hash"
}

# The proposal hash covers only the proposal: everything before the first
# appended "### Record", so an interrupted decide can be retried safely.
proposal_digest() { # file → sha256:<hex>
  local tmp d
  tmp="$(mktemp "${TMPDIR:-/tmp}/pex-dec.XXXXXX")"
  awk '/^### Record [0-9]+ - / { rec = 1; exit } { l[++n] = $0 } END { if (rec && n && l[n] == "") n--; for (i = 1; i <= n; i++) print l[i] }' "$1" > "$tmp"
  d="$(pex_sha256 "$tmp")"
  rm -f "$tmp"
  printf 'sha256:%s' "$d"
}
last_record_field() { # file key → value of the last "- Key: " line
  awk -v k="- $2: " 'index($0, k) == 1 { v = substr($0, length(k) + 1) } END { print v }' "$1"
}

append_record() { # file, record-text
  local n
  n="$(grep -c '^### Record ' "$1" || true)"
  chmod u+w "$1"
  printf '\n### Record %s - %s\n%s\n' "$((n + 2))" "$(pex_now)" "$2" >> "$1"
  chmod a-w "$1"
}

cmd_decide() {
  local dec f row owner gate
  load "$(pos 0)"
  dec="$(pos 1)"
  f="$IDIR/decisions/$dec.md"
  need option human capacity wording reason hash consequences receipt
  row="$(pex_row_by_id "$MAN" Decisions "$dec")"
  [ -n "$row" ] || pex_refuse "$dec has not been proposed (pex.sh propose)"
  [ "$(pex_cell "$row" 4)" = "proposed" ] || pex_refuse "$dec is $(pex_cell "$row" 4); corrections append a superseding decision instead"
  gate="$(pex_cell "$row" 2)"; owner="$(pex_cell "$row" 3)"
  [ "$(opt hash)" = "$(pex_cell "$row" 5)" ] || pex_refuse "--hash $(opt hash) is not the proposal hash $(pex_cell "$row" 5) the human reviewed"
  [ "$(proposal_digest "$f")" = "$(pex_cell "$row" 5)" ] || pex_refuse "decisions/$dec.md changed after it was proposed"
  [ "$(opt capacity)" = "$owner" ] || pex_refuse "$dec is owned by $owner; one owner per decision (got --capacity $(opt capacity))"
  require_holds "$(opt human)" "$owner" "the owner of $dec"
  check_receipt "$(opt receipt)"
  require_policy_current
  grep -qxF "### $(opt option)" "$f" || [ "$(opt option)" = "Defer/status quo" ] || pex_refuse "--option must match a proposed '### Option X - name' heading or 'Defer/status quo'"
  require_no_blocking "$gate"
  if grep -q '^- Status: decided$' "$f"; then
    # An earlier decide appended its record but stopped before MANIFEST.md was written.
    [ "$(last_record_field "$f" "Candidate hash")" = "$(opt hash)" ] && [ "$(last_record_field "$f" Human)" = "$(pex_clean "$(opt human)")" ] \
      && [ "$(last_record_field "$f" Option)" = "$(pex_clean "$(opt option)")" ] \
      || pex_refuse "decisions/$dec.md already holds a decided record that MANIFEST.md does not, and it differs from this decision; a human resolves that before anything is recorded"
  else
  append_record "$f" "- Status: decided
- Option: $(pex_clean "$(opt option)")
- Human decision: $(pex_clean "$(opt wording)")
- Human: $(pex_clean "$(opt human)")
- Capacity: $owner
- Reason: $(pex_clean "$(opt reason)")
- Candidate hash: $(opt hash)
- Receipt source/reference: $(pex_clean "$(opt receipt)")
- Consequences acknowledged: $(pex_clean "$(opt consequences)")"
  fi
  pex_table_set_cell "$MAN" Decisions "$dec" 4 decided
  run "verify-design --decisions" bash "$HERE/verify-design.sh" --decisions "$f"
  pex_ok "$dec decided by $(opt human) ($owner): $(opt option)"
}

cmd_decision_supersede() {
  local dec by f row
  load "$(pos 0)"
  dec="$(pos 1)"
  need by human capacity reason receipt
  by="$(opt by)"
  f="$IDIR/decisions/$dec.md"
  row="$(pex_row_by_id "$MAN" Decisions "$dec")"
  [ -n "$row" ] || pex_refuse "$dec is not a recorded decision"
  [ "$(pex_cell "$row" 4)" != "superseded" ] || pex_refuse "$dec is already superseded"
  [ -n "$(pex_row_by_id "$MAN" Decisions "$by")" ] || pex_refuse "$by must be proposed before it can supersede $dec"
  [ "$(pex_nodes "$IDIR/decisions/$by.md" | awk -F'\t' '$1 == "FIELD" && $3 == "Supersedes" { print $4; exit }')" = "$dec" ] \
    || pex_refuse "$by does not declare 'Supersedes: $dec'"
  [ "$(opt capacity)" = "$(pex_cell "$row" 3)" ] || pex_refuse "only the owner of $dec ($(pex_cell "$row" 3)) supersedes it"
  require_holds "$(opt human)" "$(opt capacity)"
  check_receipt "$(opt receipt)"
  # Idempotent after an interruption between the record append and MANIFEST.md.
  grep -qxF -- "- Superseded-by: $by" "$f" || append_record "$f" "- Status: superseded
- Superseded-by: $by
- Human: $(pex_clean "$(opt human)")
- Reason: $(pex_clean "$(opt reason)")
- Receipt source/reference: $(pex_clean "$(opt receipt)")"
  pex_table_set_cell "$MAN" Decisions "$dec" 4 superseded
  pex_table_set_cell "$MAN" Decisions "$dec" 6 "$by"
  pex_ok "$dec superseded by $by; original wording preserved"
}

cmd_freeze() {
  local type files parents allowed ver prev last bdir f p cited id src hash row
  load "$(pos 0)"
  type="$(pos 1)"
  terminal && pex_refuse "$ID is $(status_now)"
  case "$type" in
    requirements) files="00-brief.md 01-stakeholders.md 02-requirements.md"; parents=""; allowed="discovery requirements-rework" ;;
    design) files="03-options.md 04-system-design.md 05-data-and-risk.md"; parents="requirements"; allowed="designing design-rework" ;;
    delivery) files="06-delivery-map.md"; parents="requirements design"; allowed="slicing" ;;
    handoff) files="07-execution-handoff.md"; parents="requirements design delivery"; allowed="slicing readiness-rework" ;;
    *) pex_die "usage: pex.sh freeze I-NNN <requirements|design|delivery|handoff>" ;;
  esac
  in_list "$(status_now)" $allowed || pex_refuse "a $type candidate is frozen by its author from status: $allowed (current: $(status_now))"
  for p in $parents; do require_current_approved "$p"; done
  for f in $files; do [ -f "$IDIR/drafts/$f" ] || pex_refuse "missing drafts/$f"; done

  prev="$(latest_ver "$type")"
  # Number past any bundle directory left by an interrupted freeze, recorded or not.
  last="$(ls -d "$IDIR/baselines/$type"/v[0-9][0-9][0-9] 2>/dev/null | LC_ALL=C sort | tail -1)"
  last="$(basename "${last:-v000}")"
  [ -z "$prev" ] || [ "$(printf '%s\n%s\n' "$prev" "$last" | LC_ALL=C sort | tail -1)" = "$last" ] || last="$prev"
  ver="$(printf 'v%03d' $((10#${last#v} + 1)))"
  bdir="$IDIR/baselines/$type/$ver"
  mkdir -p "$bdir/artifacts"
  for f in $files; do cp "$IDIR/drafts/$f" "$bdir/artifacts/$f"; done
  if [ "$type" = "design" ] && ls "$IDIR/drafts/adr/"*.md >/dev/null 2>&1; then
    mkdir -p "$bdir/artifacts/adr"
    cp "$IDIR/drafts/adr/"*.md "$bdir/artifacts/adr/"
  fi

  # Snapshot every decision and evidence record the candidate cites.
  cited="$(find "$bdir/artifacts" -type f -name '*.md' -exec cat {} + | grep -oE '(DEC|SRC)-[0-9]{3,}' | LC_ALL=C sort -u || true)"
  local sub
  for id in $cited; do
    case "$id" in DEC-*) src="$IDIR/decisions/$id.md"; sub=decisions ;; *) src="$IDIR/evidence/$id.md"; sub=evidence ;; esac
    if [ ! -f "$src" ]; then
      rm -rf "$bdir"
      pex_refuse "the candidate cites $id but $sub/$id.md does not exist; nothing was frozen"
    fi
    mkdir -p "$bdir/artifacts/$sub"
    cp "$src" "$bdir/artifacts/$sub/$id.md"
  done

  # Durable artifacts never carry prohibited content (heuristic floor).
  local scan scanned=()
  while IFS= read -r f; do scanned+=("$f"); done < <(find "$bdir/artifacts" -type f -name '*.md' | LC_ALL=C sort)
  if ! scan="$(pex_scan_prohibited ${scanned[@]+"${scanned[@]}"})"; then
    printf '%s\n' "$scan" >&2
    rm -rf "$bdir"
    pex_refuse "the candidate appears to contain prohibited content; redact it in drafts/ and freeze again (nothing was frozen)"
  fi

  {
    printf '# Bundle %s %s\n\n' "$type" "$ver"
    printf 'Initiative: %s\n' "$ID"
    printf 'Type: %s\n' "$type"
    printf 'Version: %s\n' "$ver"
    printf 'Frozen: %s\n' "$(pex_now)"
    for p in $parents; do printf 'Parent-%s: %s\n' "$p" "$(ref_of "$p")"; done
    if [ -n "$prev" ]; then printf 'Previous: %s %s\n' "$prev" "$(bl_hash "$type" "$prev")"; else printf 'Previous: none\n'; fi
    printf '\n| Path | SHA-256 |\n| --- | --- |\n'
    (cd "$bdir" && find artifacts -type f | LC_ALL=C sort) | while IFS= read -r f; do
      printf '| %s | %s |\n' "$f" "$(pex_sha256 "$bdir/$f")"
    done
  } > "$bdir/MANIFEST.md"
  chmod -R a-w "$bdir"
  hash="sha256:$(pex_sha256 "$bdir/MANIFEST.md")"

  # An earlier candidate that was never approved is withdrawn, not deleted.
  rows="$(pex_table_rows "$MAN" Baselines)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    if [ "$(pex_cell "$row" 2)" = "$type" ] && [ "$(pex_cell "$row" 5)" = "candidate" ]; then
      pex_table_set_cell "$MAN" Baselines "$(pex_cell "$row" 1)" 5 withdrawn
    fi
  done <<EOF
$rows
EOF
  pex_table_append "$MAN" Baselines "| $type/$ver | $type | $ver | $hash | candidate |"
  pex_ok "froze $type $ver (read-only) — candidate hash $hash"
  printf '%s\n' "$hash"
}

# Preconditions for entering a status, independent of where it is entered from.
# Also rerun when an unblocked initiative is restored to its earlier status.
preconditions() { # target
  local ver hash
  case "$1" in
    intake|discovery|options-rework|slicing|requirements-rework|design-rework|readiness-rework|cancelled|superseded|handoff-rejected) : ;;
    requirements-review)
      require_gate1
      ver="$(latest_ver requirements)"; [ -n "$ver" ] || pex_refuse "freeze a requirements candidate first (pex.sh freeze $ID requirements)"
      [ "$(bl_state requirements "$ver")" = "candidate" ] || pex_refuse "requirements $ver is $(bl_state requirements "$ver"), not a candidate"
      verify_bundle requirements "$ver"
      verify_requirements_candidate "$ver" ;;
    requirements-approval)
      ver="$(latest_ver requirements)"; hash="$(bl_hash requirements "$ver")"
      review_check requirements "$hash" 'PASS' independent-challenger
      require_no_blocking 2 ;;
    requirements-approved) require_current_approved requirements ;;
    options-review)
      require_current_approved requirements
      [ -n "$(pex_table_rows "$MAN" Decisions | awk -F'|' '{ g = $3; s = $5; gsub(/ /, "", g); gsub(/ /, "", s); if (g == "3" && s == "proposed") print }')" ] \
        || pex_refuse "no proposed gate-3 direction decision (pex.sh propose)"
      run "verify-design --decisions" bash "$HERE/verify-design.sh" --decisions "$IDIR/decisions" ;;
    designing)
      require_current_approved requirements
      run "verify-design --decisions" bash "$HERE/verify-design.sh" --decisions "$IDIR/decisions" --require-decided-gate 3
      [ -z "$(pex_table_rows "$MAN" Decisions | awk -F'|' '{ g = $3; s = $5; gsub(/ /, "", g); gsub(/ /, "", s); if (g == "3" && s == "proposed") print }')" ] \
        || pex_refuse "a gate-3 direction decision is still proposed; its named human owner must decide it"
      require_no_blocking 3 ;;
    design-review)
      require_current_approved requirements
      ver="$(latest_ver design)"; [ -n "$ver" ] || pex_refuse "freeze a design candidate first"
      [ "$(bl_state design "$ver")" = "candidate" ] || pex_refuse "design $ver is $(bl_state design "$ver"), not a candidate"
      verify_bundle design "$ver"
      verify_design_candidate "$ver" ;;
    design-approval)
      ver="$(latest_ver design)"; hash="$(bl_hash design "$ver")"
      review_check design "$hash" 'PASS' architecture-reviewer
      require_no_blocking 4 ;;
    design-approved) require_current_approved design ;;
    delivery-approval)
      require_current_approved design
      ver="$(latest_ver delivery)"; [ -n "$ver" ] || pex_refuse "freeze a delivery candidate first"
      [ "$(bl_state delivery "$ver")" = "candidate" ] || pex_refuse "delivery $ver is $(bl_state delivery "$ver"), not a candidate"
      verify_bundle delivery "$ver"
      verify_delivery_candidate "$ver"
      require_no_blocking 5 ;;
    readiness-review)
      require_current_approved delivery
      ver="$(latest_ver handoff)"; [ -n "$ver" ] || pex_refuse "freeze a handoff candidate first"
      [ "$(bl_state handoff "$ver")" = "candidate" ] || pex_refuse "handoff $ver is $(bl_state handoff "$ver"), not a candidate"
      verify_bundle handoff "$ver"
      verify_handoff_candidate "$ver"
      drift_check "$ver" || pex_refuse "the packet base SHA is stale; refresh it (packet-only) or reopen the impacted gate"
      require_no_blocking 6 ;;
    handoff-approval)
      ver="$(latest_ver handoff)"; hash="$(bl_hash handoff "$ver")"
      review_check readiness "$hash" 'READY|READY WITH ACCEPTED RISKS' independent-challenger
      require_no_blocking 6 ;;
    ready|ready-with-accepted-risks) require_current_approved handoff ;;
    *) pex_die "unknown status '$1'" ;;
  esac
}

decline_receipt() { # capacities that decide at the current status — the human's exact reason for declining
  local c ok=0
  need human wording receipt
  for c in "$@"; do
    if holds "$(opt human)" "$c"; then ok=1; fi
  done
  [ "$ok" = 1 ] || pex_refuse "'$(opt human)' does not hold a deciding capacity at $(status_now) (${*:-none}); only the human who owns this decision declines it or requests changes"
  check_receipt "$(opt receipt)"
}

cmd_transition() {
  local target cur from_ok q qrow route
  load "$(pos 0)"
  target="$(pos 1)"
  need evidence
  cur="$(status_now)"
  terminal && pex_refuse "$ID is $cur; nothing moves after that"
  [ "$cur" != "blocked:stakeholder" ] || [ "$target" = "cancelled" ] || [ "$target" = "superseded" ] \
    || pex_refuse "$ID is blocked:stakeholder on $(pex_field "$MAN" Blocked-on); use pex.sh unblock once it is answered"
  from_ok=""
  case "$target" in
    discovery) from_ok="intake" ;;
    blocked:stakeholder)
      q="$(opt question)"
      [ -n "$q" ] || pex_refuse "--question Q-NNN (the blocking question with no available authorized answerer) is required"
      qrow="$(pex_row_by_id "$MAN" Questions "$q")"
      [ -n "$qrow" ] && [ "$(pex_cell "$qrow" 2)" = "blocking" ] && [ "$(pex_cell "$qrow" 8)" = "open" ] \
        || pex_refuse "$q must be an open blocking question"
      pex_set_field "$MAN" Blocked-from-status "$cur"
      pex_set_field "$MAN" Blocked-from-owner "$(pex_field "$MAN" Current-owner)"
      pex_set_field "$MAN" Blocked-on "$q"
      set_status blocked:stakeholder "$(opt evidence) (waiting on $(pex_cell "$qrow" 5) for $q)"
      pex_ok "$ID blocked:stakeholder on $q (from $cur)"
      return ;;
    requirements-review) from_ok="discovery requirements-rework" ;;
    requirements-rework)
      case "$cur" in
        requirements-review) review_check requirements "$(bl_hash requirements "$(latest_ver requirements)")" 'CHANGES_REQUESTED' independent-challenger ;;
        requirements-approval) decline_receipt product-owner ;;
      esac
      from_ok="requirements-review requirements-approval" ;;
    requirements-approval) from_ok="requirements-review" ;;
    options-review) from_ok="requirements-approved options-rework" ;;
    options-rework)
      if [ "$cur" = "options-review" ]; then decline_receipt $(proposed_owners); fi
      from_ok="options-review" ;;
    designing) from_ok="options-review" ;;
    design-review) from_ok="designing design-rework" ;;
    design-rework)
      case "$cur" in
        design-review) review_check design "$(bl_hash design "$(latest_ver design)")" 'CHANGES_REQUESTED' architecture-reviewer ;;
        design-approval) decline_receipt architect risk-owner data-owner ;;
      esac
      from_ok="design-review design-approval" ;;
    design-approval) from_ok="design-review" ;;
    slicing)
      if [ "$cur" = "delivery-approval" ]; then decline_receipt product-owner delivery-rep; fi
      from_ok="design-approved delivery-approval" ;;
    delivery-approval) from_ok="slicing" ;;
    readiness-review) from_ok="slicing readiness-rework" ;;
    readiness-rework)
      case "$cur" in
        readiness-review) review_check readiness "$(bl_hash handoff "$(latest_ver handoff)")" 'NOT READY' independent-challenger ;;
        handoff-approval) decline_receipt product-owner risk-owner ;;
        handoff-rejected)
          route="$(pex_table_rows "$MAN" "Execution handoff receipts" | awk -F'|' '$5 ~ /rejected/ { r = $6 } END { print r }')"
          case "$route" in *"route=readiness-rework"*) ;; *) pex_refuse "the recorded execution rejection routes elsewhere ($route); reopen that gate with pex.sh invalidate" ;; esac ;;
      esac
      from_ok="readiness-review handoff-approval handoff-rejected" ;;
    handoff-approval) from_ok="readiness-review" ;;
    cancelled|superseded)
      need human wording receipt
      require_holds "$(opt human)" "$(pex_config supersession_authority sponsor)" "only the authorized human stops or replaces an initiative"
      check_receipt "$(opt receipt)"
      set_status "$target" "$(opt evidence) — $(opt human): \"$(opt wording)\" [$(opt receipt)]"
      pex_ok "$ID $target"
      return ;;
    requirements-approved|design-approved|ready|ready-with-accepted-risks)
      pex_refuse "$target is entered only by pex.sh approve with a human receipt" ;;
    handoff-rejected) pex_refuse "use pex.sh reject to record an execution-team rejection" ;;
    *) pex_die "unknown status '$target'" ;;
  esac
  in_list "$cur" $from_ok || pex_refuse "$target cannot be entered from $cur (allowed from: $from_ok)"
  preconditions "$target"
  if [ "$target" = "discovery" ] || [ "$target" = "requirements-review" ]; then :; fi
  set_status "$target" "$(opt evidence)${OPT_wording:+ — $(opt human): \"$(opt wording)\" [$(opt receipt)]}"
  pex_ok "$ID $cur → $target (owner: $(pex_field "$MAN" Current-owner))"
}

cmd_unblock() {
  local q row back
  load "$(pos 0)"
  need evidence
  [ "$(status_now)" = "blocked:stakeholder" ] || pex_refuse "$ID is not blocked"
  q="$(pex_field "$MAN" Blocked-on)"
  row="$(pex_row_by_id "$MAN" Questions "$q")"
  [ "$(pex_cell "$row" 8)" = "answered" ] || pex_refuse "$q is still open; an authorized answer with a receipt comes first"
  back="$(pex_field "$MAN" Blocked-from-status)"
  preconditions "$back"
  pex_set_field "$MAN" Blocked-from-status none
  pex_set_field "$MAN" Blocked-from-owner none
  pex_set_field "$MAN" Blocked-on none
  set_status "$back" "$(opt evidence) ($q answered; preconditions rechecked)"
  pex_ok "$ID restored to $back"
}

residual_risks_needing_acceptance() { # design-ver → "RISK-ID:owner" lines
  find "$(current_artifacts requirements)" "$(artifacts design "$1")" -type f -name '*.md' -exec awk -f "$PEX_NODES_AWK" {} + | awk -F'\t' '
    $1 == "NODE" && $2 ~ /^RISK-/ { ids[++n] = $2 }
    $1 == "FIELD" && $2 ~ /^RISK-/ { f[$2, $3] = $4 }
    END { for (i = 1; i <= n; i++) if (f[ids[i], "Residual"] == "yes") print ids[i] ":" f[ids[i], "Acceptance-owner"] }' | LC_ALL=C sort -u
}

require_risks_accepted() { # "RISK:owner" items, then the artifact dirs the risks are read from
  local items="$1" item rid owner row now
  shift
  for item in $items; do
    rid="${item%%:*}"; owner="${item#*:}"
    [ -n "$owner" ] || pex_refuse "residual risk $rid names no Acceptance-owner"
    row="$(pex_row_by_id "$MAN" Risks "$rid")"
    [ -n "$row" ] && [ "$(pex_cell "$row" 3)" = "accepted" ] || pex_refuse "residual risk $rid has not been accepted by its named human owner ($owner): pex.sh risk accept $ID $rid ..."
    [ "$owner" = "$(pex_cell "$row" 2)" ] || pex_refuse "$rid names $owner as acceptance owner but was accepted as $(pex_cell "$row" 2)"
    now="$(risk_digest "$rid" "$@")"
    [ "$(pex_cell "$row" 7)" = "$now" ] || pex_refuse "$rid changed after $(pex_cell "$row" 4) accepted it (accepted wording $(pex_cell "$row" 7), now ${now:-undefined}); its owner accepts the current wording again"
  done
}

cmd_approve() {
  local type ver hash caps c o status_needed required gate approved_caps missing next evidence verdict="" risks old
  load "$(pos 0)"
  type="$(pos 1)"; ver="$(pos 2)"
  need hash human capacities wording consequences receipt
  case "$type" in
    requirements) status_needed="requirements-approval"; required="product-owner"; gate=2 ;;
    design) status_needed="design-approval"; required="architect"; gate=4 ;;
    delivery) status_needed="delivery-approval"; required="product-owner"; gate=5 ;;
    handoff) status_needed="handoff-approval"; required="product-owner"; gate=6 ;;
    *) pex_die "usage: pex.sh approve I-NNN <requirements|design|delivery|handoff> vNNN ..." ;;
  esac
  # Gate 5: the delivery representative confirms feasibility (not estimates).
  if [ "$type" = "delivery" ] && [ "$(pex_config delivery_feasibility required)" = "required" ]; then
    required="$required delivery-rep"
  fi
  [ "$(status_now)" = "$status_needed" ] || pex_refuse "$type approval happens at $status_needed (current: $(status_now))"
  [ "$ver" = "$(latest_ver "$type")" ] || pex_refuse "$ver is not the latest frozen $type candidate ($(latest_ver "$type"))"
  [ "$(bl_state "$type" "$ver")" = "candidate" ] || pex_refuse "$type $ver is $(bl_state "$type" "$ver")"
  verify_bundle "$type" "$ver"
  hash="$(bl_hash "$type" "$ver")"
  [ "$(opt hash)" = "$hash" ] || pex_refuse "approval must name the exact reviewed candidate hash $hash (got $(opt hash))"
  check_receipt "$(opt receipt)"
  require_policy_current
  caps="$(printf '%s' "$(opt capacities)" | tr ',' ' ')"
  for c in $caps; do
    in_list "$c" $CAPACITIES || pex_refuse "unknown capacity $c"
    require_holds "$(opt human)" "$c"
    printf '%s' "$(opt consequences)" | grep -q "$c:" || pex_refuse "no consequence summary acknowledged for capacity $c (expected \"$c: <what becomes fixed, residual risk, what stays reversible, what a later change invalidates>\")"
  done
  require_no_blocking "$gate"
  require_sensitive_owners

  case "$type" in
    requirements) review_check requirements "$hash" 'PASS' independent-challenger ;;
    design)
      review_check design "$hash" 'PASS' architecture-reviewer
      risks="$(residual_risks_needing_acceptance "$ver")"
      [ -z "$risks" ] || required="$required risk-owner"
      [ "$(pex_field "$MAN" Profile)" != "sensitive" ] || required="$required data-owner risk-owner"
      require_risks_accepted "$risks" "$(current_artifacts requirements)" "$(artifacts design "$ver")" ;;
    delivery) verify_delivery_candidate "$ver" ;;
    handoff)
      review_check readiness "$hash" 'READY|READY WITH ACCEPTED RISKS' independent-challenger
      verdict="$REVIEW_VERDICT"
      verify_handoff_candidate "$ver"
      drift_check "$ver" || pex_refuse "repository drift: the packet base SHA is stale"
      if [ "$verdict" = "READY WITH ACCEPTED RISKS" ]; then
        required="$required risk-owner"
        risks=""
        for c in $(pex_field "$REVIEW_FILE" Residual-risks | tr ',' ' '); do
          printf '%s' "$c" | grep -qE '^RISK-[0-9]{3,}$' || pex_refuse "Residual-risks entry '$c' in $(basename "$REVIEW_FILE") is not a RISK-NNN id"
          o="$(risk_field "$c" Acceptance-owner "$(current_artifacts requirements)" "$(current_artifacts design)" "$(current_artifacts delivery)" "$(artifacts handoff "$ver")")"
          [ -n "$o" ] || pex_refuse "READY WITH ACCEPTED RISKS names $c, but no RISK node with an Acceptance-owner defines it in the approved baselines or this packet"
          risks="$risks $c:$o"
        done
        [ -n "$risks" ] || pex_refuse "READY WITH ACCEPTED RISKS names no Residual-risks"
        require_risks_accepted "$risks" "$(current_artifacts requirements)" "$(current_artifacts design)" "$(current_artifacts delivery)" "$(artifacts handoff "$ver")"
      fi
      if [ "$(pex_field "$MAN" Profile)" = "sensitive" ] && [ "$(pex_config sensitive_workflows fail-closed)" != "enabled" ]; then
        pex_refuse "sensitive initiatives are fail-closed in this release: handoff authorization is blocked until the documented live sensitive acceptance run passes and the project sets sensitive_workflows=enabled"
      fi ;;
  esac

  pex_table_append "$MAN" Approvals "| $type/$ver | $hash | $(pex_clean "$(opt human)") | $(printf '%s' "$caps" | tr ' ' ',') | $(pex_now) | $(pex_clean "$(opt wording)") | $(pex_clean "$(opt receipt)") | $(pex_clean "$(opt consequences)") |"

  approved_caps="$(pex_table_rows "$MAN" Approvals | awk -F'|' -v k="$type/$ver" -v h="$hash" '{ a = $2; b = $3; gsub(/ /, "", a); gsub(/ /, "", b); if (a == k && b == h) { c = $5; gsub(/ /, "", c); print c } }' | tr ',' '\n')"
  missing=""
  for c in $required; do
    printf '%s\n' "$approved_caps" | grep -qxF "$c" || missing="$missing $c"
  done
  if [ -n "$missing" ]; then
    pex_ok "approval by $(opt human) recorded for $type $ver; still required from:$missing"
    return
  fi

  old="$(current_ver "$type")"
  if [ "$old" != "none" ] && [ "$(bl_state "$type" "$old")" = "approved" ]; then
    pex_table_set_cell "$MAN" Baselines "$type/$old" 5 superseded
  fi
  pex_table_set_cell "$MAN" Baselines "$type/$ver" 5 approved
  pex_set_field "$MAN" "Current-$type" "$ver"
  pex_set_field "$MAN" Coverage "$(pex_clean "$(coverage_summary "$type" "$ver" "$hash")")"
  evidence="$type $ver approved by $(opt human) ($(printf '%s' "$caps" | tr ' ' ',')) against $hash"
  case "$type" in
    requirements) next="requirements-approved" ;;
    design) next="design-approved" ;;
    delivery) next="slicing"; evidence="$evidence; draft the Now-slice handoff packet" ;;
    handoff)
      if [ "$verdict" = "READY WITH ACCEPTED RISKS" ]; then next="ready-with-accepted-risks"; else next="ready"; fi ;;
  esac
  set_status "$next" "$evidence"
  pex_ok "$evidence → $next"
}

gate_types() { # gate → affected baseline types (that gate and everything downstream)
  case "$1" in
    1|2) printf 'requirements design delivery handoff' ;;
    3|4) printf 'design delivery handoff' ;;
    5) printf 'delivery handoff' ;;
    6) printf 'handoff' ;;
  esac
}
gate_status() {
  case "$1" in
    1) printf 'discovery' ;; 2) printf 'requirements-rework' ;; 3) printf 'options-rework' ;;
    4) printf 'design-rework' ;; 5) printf 'slicing' ;; 6) printf 'readiness-rework' ;;
  esac
}
route_gate() {
  case "$1" in
    discovery) printf 1 ;; requirements-rework) printf 2 ;; options-review) printf 3 ;;
    design-rework) printf 4 ;; slicing) printf 5 ;; readiness-rework) printf 6 ;;
  esac
}

cmd_invalidate() {
  local g impact i ig t v row invalidated="" authority route
  load "$(pos 0)"
  need from_gate impact reason human receipt
  g="$(opt from_gate)"
  printf '%s' "$g" | grep -qE '^[1-6]$' || pex_refuse "--from-gate must be 1..6"
  terminal && pex_refuse "$ID is $(status_now)"
  authority="$(pex_config supersession_authority sponsor)"
  if ! holds "$(opt human)" "$authority"; then
    [ "$g" = "2" ] && holds "$(opt human)" product-owner || pex_refuse "only the recorded $authority (or the product-owner for the requirements baseline) may reopen approved baselines"
  fi
  check_receipt "$(opt receipt)"
  impact="$(opt impact)"
  for i in $(printf '%s' "$impact" | tr ',' ' '); do
    printf '%s' "$i" | grep -qE '^(OUTCOME|BR|FR|NFR|CON|RISK|VER|DEC|ADR|SLICE|TASK)-[0-9]{3,}$' || pex_refuse "impact set entry '$i' is not an OUTCOME/BR/FR/NFR/CON/RISK/VER/DEC/ADR/SLICE/TASK id"
    ig="$(owning_gate_of "$i")"
    [ -n "$ig" ] || pex_refuse "impact set entry $i does not exist in $ID's drafts, decisions or baselines"
    [ "$g" -le "$ig" ] || pex_refuse "$i is owned by gate $ig; changing it reopens gate $ig or earlier, not gate $g"
  done
  if [ "$(status_now)" = "handoff-rejected" ]; then
    route="$(pex_table_rows "$MAN" "Execution handoff receipts" | awk -F'|' '$5 ~ /rejected/ { r = $6 } END { print r }' | sed 's/.*route=\([a-z-]*\).*/\1/')"
    [ "$(route_gate "$route")" = "$g" ] || pex_refuse "the execution rejection was routed to $route (gate $(route_gate "$route")), not gate $g"
  fi
  for t in $(gate_types "$g"); do
    rows="$(pex_table_rows "$MAN" Baselines)"
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      if [ "$(pex_cell "$row" 2)" = "$t" ]; then
        case "$(pex_cell "$row" 5)" in
          approved) pex_table_set_cell "$MAN" Baselines "$(pex_cell "$row" 1)" 5 invalidated ;;
          candidate) pex_table_set_cell "$MAN" Baselines "$(pex_cell "$row" 1)" 5 withdrawn ;;
        esac
      fi
    done <<EOF
$rows
EOF
    v="$(current_ver "$t")"
    [ "$v" = "none" ] || invalidated="$invalidated $t/$v"
  done
  pex_table_append "$MAN" Invalidations "| $(pex_now) | $g | $(pex_clean "$impact") | $(pex_clean "${invalidated# }") | $(pex_clean "$(opt reason)") | $(pex_clean "$(opt human)") | $(pex_clean "$(opt receipt)") |"
  pex_set_field "$MAN" Blocked-from-status none
  pex_set_field "$MAN" Blocked-from-owner none
  pex_set_field "$MAN" Blocked-on none
  set_status "$(gate_status "$g")" "gate $g reopened by $(opt human): $(opt reason); invalidated:${invalidated:- none}"
  pex_ok "approvals invalidated:${invalidated:- none}; original baselines and receipts unchanged; status $(gate_status "$g")"
}

cmd_reject() {
  local route v exported commit h
  load "$(pos 0)"
  need route reason source
  route="$(opt route)"
  in_list "$(status_now)" ready ready-with-accepted-risks || pex_refuse "only an authorized (ready) packet can be rejected by execution"
  [ -n "$(route_gate "$route")" ] || pex_refuse "--route must be discovery, requirements-rework, options-review, design-rework, slicing or readiness-rework"
  v="$(current_ver handoff)"
  h="$(bl_hash handoff "$v")"
  # Execution can only reject what it received: the source must cite the export.
  exported="$(pex_table_rows "$MAN" "Execution handoff receipts" | awk -F'|' -v k="handoff/$v" '{ a = $3; e = $5; gsub(/ /, "", a); gsub(/ /, "", e); if (a == k && e == "exported") print $6 }' | tail -1)"
  [ -n "$exported" ] || pex_refuse "handoff/$v was never exported; execution rejects a packet it received (pex.sh export first)"
  commit="$(printf '%s' "$exported" | sed -n 's/.*commit=\([0-9a-f]\{7,\}\).*/\1/p')"
  case "$(opt source)" in
    *"$h"*) ;;
    *) [ -n "$commit" ] && case "$(opt source)" in *"$commit"*) true ;; *) false ;; esac \
         || pex_refuse "--source must cite the exported reference being rejected (commit ${commit:-none} or $h) along with the execution-side reference" ;;
  esac
  pex_table_set_cell "$MAN" Baselines "handoff/$v" 5 invalidated
  pex_table_append "$MAN" "Execution handoff receipts" "| $(pex_now) | handoff/$v | $(bl_hash handoff "$v") | rejected | route=$route; source=$(pex_clean "$(opt source)"); reason=$(pex_clean "$(opt reason)") |"
  set_status handoff-rejected "execution rejected handoff/$v: $(opt reason) (route $route)"
  if [ "$route" = "readiness-rework" ]; then
    pex_ok "recorded; next: pex.sh transition $ID readiness-rework --evidence ... (packet-only)"
  else
    pex_ok "recorded; next: pex.sh invalidate $ID --from-gate $(route_gate "$route") ... with the authorized human"
  fi
}

cmd_check_drift() {
  local v
  load "$(pos 0)"
  v="$(current_ver handoff)"
  [ "$v" != "none" ] || v="$(latest_ver handoff)"
  [ -n "$v" ] || pex_refuse "no handoff packet frozen yet"
  drift_check "$v" "$(opt repo)"
}

cmd_export() {
  local t v h parent rel commit
  load "$(pos 0)"
  in_list "$(status_now)" ready ready-with-accepted-risks || pex_refuse "export needs status ready or ready-with-accepted-risks (current: $(status_now))"
  require_no_blocking 6
  require_policy_current
  for t in $TYPES; do
    require_current_approved "$t"
    verify_bundle "$t" "$(current_ver "$t")"
  done
  v="$(current_ver handoff)"
  for t in requirements design delivery; do
    parent="$(pex_field "$IDIR/baselines/handoff/$v/MANIFEST.md" "Parent-$t")"
    [ "$parent" = "$(ref_of "$t")" ] || pex_refuse "handoff $v was built on $t $parent, but the current approved $t is $(ref_of "$t"); stale artifacts cannot be exported"
  done
  verify_handoff_candidate "$v"
  drift_check "$v" || pex_refuse "repository drift; reject the packet to readiness-rework"
  h="$(bl_hash handoff "$v")"
  rel=".discovery/$ID/baselines/handoff/$v"
  case "$(pex_config handoff_consumption git-reference)" in
    git-reference)
      git -C "$PEX_ROOT_DIR" rev-parse --git-dir >/dev/null 2>&1 || pex_refuse "handoff_consumption=git-reference but $PEX_ROOT_DIR is not a git repository"
      git -C "$PEX_ROOT_DIR" ls-files --error-unmatch ".discovery/$ID/MANIFEST.md" "$rel/MANIFEST.md" >/dev/null 2>&1 \
        || pex_refuse "commit the initiative first: a Git reference must point at the committed approvals (.discovery/$ID/MANIFEST.md) and bundles ($rel)"
      [ -z "$(git -C "$PEX_ROOT_DIR" status --porcelain -- ".discovery/$ID" | grep -v '\.MANIFEST\.md\.work' || true)" ] \
        || pex_refuse "commit the initiative first: uncommitted changes under .discovery/$ID (approvals, reviews, decisions or baselines)"
      commit="$(git -C "$PEX_ROOT_DIR" rev-parse HEAD)" ;;
    *) commit="not-a-git-reference" ;;
  esac
  pex_table_append "$MAN" "Execution handoff receipts" "| $(pex_now) | handoff/$v | $h | exported | commit=$commit |"
  printf 'Handoff: %s handoff/%s\n' "$ID" "$v"
  printf 'Aggregate-hash: %s\n' "$h"
  printf 'Git-commit: %s\n' "$commit"
  printf 'Bundle-path: %s\n' "$rel"
  printf 'Packet: %s/artifacts/07-execution-handoff.md\n' "$rel"
  printf 'Target-agent-toolkit: %s (%s)\n' "$(pex_field "$MAN" Agent-toolkit-version)" "$(pex_field "$MAN" Agent-toolkit-commit)"
  printf 'Verify: scripts/pex/pex.sh verify-bundle %s handoff %s\n' "$ID" "$v"
  pex_ok "exported $ID handoff/$v"
}

cmd_map() {
  local task v dir tsv field gate missing=""
  load "$(pos 0)"
  task="$(pos 1)"
  printf '%s' "$task" | grep -qE '^TASK-[0-9]{3,}$' || pex_die "usage: pex.sh map I-NNN TASK-NNN"
  in_list "$(status_now)" ready ready-with-accepted-risks || pex_refuse "map reads only an authorized packet (status ready or ready-with-accepted-risks; current: $(status_now))"
  require_current_approved handoff
  v="$(current_ver handoff)"
  verify_bundle handoff "$v"
  dir="$(artifacts handoff "$v")"
  tsv="$(mktemp "${TMPDIR:-/tmp}/pex-map.XXXXXX")"
  pex_nodes "$dir/07-execution-handoff.md" | awk -F'\t' -v t="$task" '$2 == t' > "$tsv"
  [ -s "$tsv" ] || { rm -f "$tsv"; pex_refuse "$task is not in handoff $v"; }
  fget() { awk -F'\t' -v k="$1" '$1 == "FIELD" && $3 == k { print $4; exit }' "$tsv"; }
  # field → owning gate that must supply it if missing
  for pair in Problem:2 Actor:2 Outcome:2 Business-value:2 Constraints:4 Fixed-decisions:4 Delegated-choices:4 \
              Risk-class:6 Risk-class-rationale:6 Smallest-viable-slice:5 Why-not-smaller:5 Blast-radius:6 \
              Permissions-and-dependencies:6 In-scope:5 Out-of-scope:5 Open-questions:6; do
    field="${pair%%:*}"; gate="${pair#*:}"
    [ -n "$(fget "$field")" ] || missing="$missing $field(gate $gate → $(gate_status "$gate"))"
  done
  if ! awk -F'\t' '$1 == "ROW" && $3 == "Acceptance criteria" && $4 ~ /^\| *AC[0-9]+ *\|/ { f = 1 } END { exit f ? 0 : 1 }' "$tsv"; then
    missing="$missing acceptance-criteria(gate 6 → readiness-rework)"
  fi
  if [ -n "$missing" ]; then
    rm -f "$tsv"
    pex_refuse "$task cannot be mapped without the execution planner inventing decisions; missing:$missing"
  fi
  printf '<!-- Deterministic mapping of %s %s from handoff/%s (%s). -->\n' "$ID" "$task" "$v" "$(bl_hash handoff "$v")"
  printf '<!-- The execution planner copies these into .agents/T-<id>.md; file scope stays theirs. -->\n\n'
  printf '**Task class:** %s — %s (proposed by the pre-execution handoff)\n\n' "$(fget Risk-class)" "$(fget Risk-class-rationale)"
  printf '## Goal\n\n%s: %s Outcome: %s Value: %s\n\n' "$(fget Actor)" "$(fget Problem)" "$(fget Outcome)" "$(fget Business-value)"
  printf '**Simplest version considered:** %s — not smaller because %s\n\n' "$(fget Smallest-viable-slice)" "$(fget Why-not-smaller)"
  printf '**Blast radius:** %s\n\n' "$(fget Blast-radius)"
  printf '## Acceptance criteria\n\n'
  awk -F'\t' '$1 == "ROW" && $3 == "Acceptance criteria" && $4 ~ /^\| *AC[0-9]+ *\|/ {
      n = split($4, c, "|"); for (i = 2; i < n; i++) { gsub(/^ +| +$/, "", c[i]) }
      printf "- [ ] %s — %s (verification %s; environment: %s; fixtures: %s; tolerance: %s; method: %s; evidence owner: %s)\n", c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9]
    }' "$tsv"
  printf '\n### Acceptance criteria ledger\n\n| AC | Met? | Reviewer evidence | Test evidence |\n| --- | --- | --- | --- |\n'
  awk -F'\t' '$1 == "ROW" && $3 == "Acceptance criteria" && $4 ~ /^\| *AC[0-9]+ *\|/ { split($4, c, "|"); gsub(/ /, "", c[2]); printf "| %s | [ ] | | |\n", c[2] }' "$tsv"
  printf '\n## Constraints\n\n'
  printf -- '- %s [links: %s]\n' "$(fget Constraints)" "$(fget Links)"
  printf -- '- Fixed decisions: %s\n' "$(fget Fixed-decisions)"
  printf -- '- Delegated to implementation: %s\n' "$(fget Delegated-choices)"
  printf -- '- In scope: %s\n- Out of scope: %s\n' "$(fget In-scope)" "$(fget Out-of-scope)"
  for field in Migration Rollout Rollback Observability Documentation; do
    printf -- '- %s: %s\n' "$field" "$(fget "$field")"
  done
  printf '\n## Files in scope\n\nNot supplied by the pre-execution handoff. The execution planner owns file scope.\n\n'
  printf '## New permissions required\n\n| Permission / dependency | Why it is unavoidable |\n| --- | --- |\n| %s | from %s handoff/%s |\n\n' "$(fget Permissions-and-dependencies)" "$ID" "$v"
  printf '## Decisions log\n\n| When | Role | Decision | Why |\n| --- | --- | --- | --- |\n'
  printf '| %s | pre-execution | requirements %s; design %s; delivery %s; handoff %s %s | approved upstream baselines |\n\n' \
    "$(pex_now)" "$(ref_of requirements)" "$(ref_of design)" "$(ref_of delivery)" "$v" "$(bl_hash handoff "$v")"
  printf '## Open questions\n\n- [ ] %s\n' "$(fget Open-questions)"
  rm -f "$tsv"
}

cmd_verify_bundle() {
  load "$(pos 0)"
  verify_bundle "$(pos 1)" "$(pos 2)"
  pex_ok "$(pos 1) $(pos 2) matches its manifest and recorded hash $(bl_hash "$(pos 1)" "$(pos 2)")"
}

cmd_trace() {
  load "$(pos 0)"
  need stage
  bash "$HERE/trace.sh" --stage "$(opt stage)" "$IDIR/drafts" "$IDIR/decisions"
}

# ================================================================================================
CMD="$1"
shift
parse_opts "$@"

# One writer at a time, all or nothing: state-changing commands hold a lock and
# edit a working copy of MANIFEST.md that replaces the real file only when the
# command finishes without a refusal.
LOCK="$DISC/.pex.lock"
LOCKED=0
case "$CMD" in status|trace|map|verify-bundle|check-drift) MUTATING=0 ;; *) MUTATING=1 ;; esac
cleanup() {
  [ -z "$WORK" ] || rm -f "$WORK"
  [ "$LOCKED" != 1 ] || rm -rf "$LOCK"
  return 0
}
trap cleanup EXIT
if [ "$MUTATING" = 1 ]; then
  tries=0
  until mkdir "$LOCK" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -lt "${PEX_LOCK_WAIT:-50}" ] || pex_die "another pex.sh command holds $LOCK (pid $(cat "$LOCK/pid" 2>/dev/null || echo unknown)); if none is running, remove that directory"
    sleep 0.2
  done
  LOCKED=1
  printf '%s\n' "$$" > "$LOCK/pid"
fi

case "$CMD" in
  new) cmd_new ;;
  status) cmd_status ;;
  capacity) cmd_capacity ;;
  profile) cmd_profile ;;
  policy) cmd_policy ;;
  frame) cmd_frame ;;
  repo) cmd_repo ;;
  question) cmd_question ;;
  assumption) cmd_assumption ;;
  risk) cmd_risk ;;
  specialist) cmd_specialist ;;
  propose) cmd_propose ;;
  decide) cmd_decide ;;
  decision-supersede) cmd_decision_supersede ;;
  freeze) cmd_freeze ;;
  transition) cmd_transition ;;
  unblock) cmd_unblock ;;
  approve) cmd_approve ;;
  invalidate) cmd_invalidate ;;
  reject) cmd_reject ;;
  check-drift) cmd_check_drift ;;
  export) cmd_export ;;
  map) cmd_map ;;
  verify-bundle) cmd_verify_bundle ;;
  trace) cmd_trace ;;
  *) pex_die "unknown command '$CMD' (pex.sh --help)" ;;
esac
if [ -n "$WORK" ] && [ -f "$WORK" ]; then
  mv "$WORK" "$MAN_REAL"
  WORK=""
fi
