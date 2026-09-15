#!/usr/bin/env bash
#
# End-to-end lifecycle through all six gates, with no LLM call. Each scenario
# plays the humans (direct receipts) and the roles (writing drafts and review
# files) and asserts that scripts/pex.sh allows exactly the transitions the
# BUILD-SPEC permits and refuses the prohibited ones for the right reason.
#
#   1. solo greenfield (routine): one human holds several capacities, review
#      loops, decision recording, residual-risk acceptance, export, then
#      supersession that invalidates approvals without touching old baselines
#   2. brownfield (standard): base SHA pinned, requirements review requests
#      changes once, repository drift rejects the packet, packet-only refresh
#   3. sensitive: triggers set a floor, a missing accountable owner blocks, and
#      handoff authorization is fail-closed in this release
#
# Run: bash test/lifecycle.sh

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FIX="$ROOT/test/fixtures/routine"
BASE="$(mktemp -d "${TMPDIR:-/tmp}/pex-lifecycle.XXXXXX")"
trap 'chmod -R u+w "$BASE" 2>/dev/null; rm -rf "$BASE"' EXIT

PASSED=0
ok() { PASSED=$((PASSED + 1)); printf 'lifecycle: ok — %s\n' "$1"; }
fail() { printf 'lifecycle: FAIL: %s\n' "$1" >&2; exit 1; }

T=""
I="I-001"
R="user-turn:test-session/msg-1"
HUMAN="Sam Solo"

P() { (cd "$T" && bash scripts/pex/pex.sh "$@"); }

expect_ok() { # description, command...
  local d="$1" out
  shift
  if ! out="$("$@" 2>&1)"; then printf '%s\n' "$out" >&2; fail "$d"; fi
  LAST="$out"
}
expect_refused() { # description, regex, command...
  local d="$1" re="$2" out
  shift 2
  if out="$("$@" 2>&1)"; then printf '%s\n' "$out" >&2; fail "$d: expected a refusal"; fi
  printf '%s' "$out" | grep -qE -- "$re" || { printf '%s\n' "$out" >&2; fail "$d: refused for the wrong reason (wanted /$re/)"; }
}

setup_target() { # dir
  T="$1"
  mkdir -p "$T"
  git -C "$T" init -q
  git -C "$T" config user.email test@example.test
  git -C "$T" config user.name test
  bash "$ROOT/bin/init.sh" --target "$T" --project-name demo --adapter claude \
    --agent-toolkit-version v0.8.0 --agent-toolkit-commit 2540481a4bb0583f0d98d7eba5d10ef761290ab4 > /dev/null
}

froze_ver() { printf '%s\n' "$LAST" | sed -n 's/.*froze [a-z]* \(v[0-9]*\).*/\1/p' | head -1; }

fill() { # dest-in-drafts source-in-fixture
  mkdir -p "$(dirname "$T/.discovery/$I/$1")"
  cp "$FIX/$2" "$T/.discovery/$I/$1"
}

write_review() { # gate pass role hash verdict findings closure-rows [residual]
  cat > "$T/.discovery/$I/reviews/$1-$2.md" <<EOF
# Review - $1 pass $2

Gate: $1
Pass: $2
Reviewer-role: $3
Fresh-context: yes
Candidate: frozen candidate
Candidate-hash: $4
Inputs: frozen candidate, charter, project guidance, prior numbered findings
Verdict: $5
Residual-risks: ${8:-none}

## Findings

$6

## Closure of earlier findings
| Finding | Pass | Closure | Note |
| --- | --- | --- | --- |
$7
EOF
}

gate1() { # profile triggers
  expect_ok "record sponsor" P capacity "$I" --capacity sponsor --human "$HUMAN" --basis "personal project; explicitly holds all roles" --wording "I own every decision here" --receipt "$R"
  for c in product-owner architect risk-owner delivery-rep; do
    expect_ok "record $c" P capacity "$I" --capacity "$c" --human "$HUMAN" --basis "personal project" --wording "yes, I am the $c" --receipt "$R"
  done
  expect_ok "profile" P profile "$I" --profile "$1" --triggers "$2" --rationale "fixture" --human "$HUMAN" --receipt "$R"
  expect_ok "policy" P policy "$I" --human "$HUMAN" --receipt "$R"
  expect_ok "frame" P frame "$I" --human "$HUMAN" --wording "worth discovering" --receipt "$R"
}

requirements_gate() { # with-changes-requested(0|1)
  local h1 h2 v1
  for f in 00-brief 01-stakeholders 02-requirements; do fill "drafts/$f.md" "drafts/$f.md"; done
  fill evidence/SRC-001.md evidence/SRC-001.md
  expect_ok "freeze requirements candidate" P freeze "$I" requirements
  h1="$(printf '%s' "$LAST" | tail -1)"
  v1="$(froze_ver)"
  expect_ok "enter requirements-review" P transition "$I" requirements-review --evidence "candidate $v1 passed structure"
  if [ "$1" = "1" ]; then
    write_review requirements 001 independent-challenger "$h1" CHANGES_REQUESTED "### F-001 - [medium] Exception path for duplicate URLs is implicit
- Where: 02-requirements.md FR-001
- Problem: duplicates are not addressed
- Why it matters: behaviour would be invented during execution
- Requested change: state the duplicate rule" ""
    expect_refused "approval refused while changes are requested" "verdict is 'CHANGES_REQUESTED'" P transition "$I" requirements-approval --evidence x
    expect_ok "route findings back to the analyst" P transition "$I" requirements-rework --evidence "F-001"
    [ "$(sed -n 's/^Current-owner: //p' "$T/.discovery/$I/MANIFEST.md")" = "business-analyst" ] || fail "CHANGES_REQUESTED did not return to the named author"
    expect_ok "freeze reworked requirements candidate" P freeze "$I" requirements
    h2="$(printf '%s' "$LAST" | tail -1)"
    REQ_VER="$(froze_ver)"
    expect_ok "re-enter review" P transition "$I" requirements-review --evidence "$REQ_VER"
    write_review requirements 002 independent-challenger "$h2" PASS "none" ""
    expect_refused "approval impossible while an earlier finding is unclosed" "F-001 .* not closed by number" P transition "$I" requirements-approval --evidence x
    write_review requirements 002 independent-challenger "$h2" PASS "none" "| F-001 | 001 | unresolved | will look later |"
    expect_refused "a finding is closed only as fixed, withdrawn, disputed or accepted-risk" "unknown closure \\(F-001=unresolved\\)" P transition "$I" requirements-approval --evidence x
    write_review requirements 002 independent-challenger "$h2" PASS "none" "| F-001 | 001 | accepted-risk | fine |"
    expect_refused "accepted-risk closure must cite a human-accepted risk" "cites no RISK-NNN that a human accepted" P transition "$I" requirements-approval --evidence x
    write_review requirements 002 independent-challenger "$h1" PASS "none" "| F-001 | 001 | fixed | duplicate rule stated |"
    expect_refused "review of an older hash cannot authorize the new candidate" "not the current candidate" P transition "$I" requirements-approval --evidence x
    write_review requirements 002 independent-challenger "$h2" PASS "none" "| F-001 | 001 | fixed | duplicate rule stated |"
    REQ_HASH="$h2"
  else
    write_review requirements 001 independent-challenger "$h1" PASS "none" ""
    REQ_VER="$v1"; REQ_HASH="$h1"
  fi
}

approve_requirements() {
  expect_ok "requirements-approval" P transition "$I" requirements-approval --evidence "challenger PASS"
  expect_refused "only the deciding human declines an approval" "does not hold a deciding capacity" P transition "$I" requirements-rework --evidence x --human "Some Agent" --wording "send it back" --receipt "$R"
  local before
  before="$(shasum -a 256 "$T/.discovery/$I/MANIFEST.md")"
  expect_refused "approval with the wrong hash" "exact reviewed candidate hash" P approve "$I" requirements "$REQ_VER" --hash sha256:0000 --human "$HUMAN" --capacities product-owner --wording yes --consequences "product-owner: fixed" --receipt "$R"
  [ "$(shasum -a 256 "$T/.discovery/$I/MANIFEST.md")" = "$before" ] || fail "a refused command changed MANIFEST.md"
  [ ! -e "$T/.discovery/$I/.MANIFEST.md.work" ] && [ ! -e "$T/.discovery/.pex.lock" ] || fail "a refused command left its working copy or lock behind"
  expect_refused "an agent receipt is never an approval" "never a receipt" P approve "$I" requirements "$REQ_VER" --hash "$REQ_HASH" --human "$HUMAN" --capacities product-owner --wording yes --consequences "product-owner: fixed" --receipt "agent:analyst-said-ok"
  expect_refused "a person without the capacity cannot approve" "not the recorded product-owner" P approve "$I" requirements "$REQ_VER" --hash "$REQ_HASH" --human "Some Agent" --capacities product-owner --wording yes --consequences "product-owner: fixed" --receipt "$R"
  expect_refused "consequences must be acknowledged per capacity" "no consequence summary" P approve "$I" requirements "$REQ_VER" --hash "$REQ_HASH" --human "$HUMAN" --capacities product-owner --wording yes --consequences "fine" --receipt "$R"
  SNAP="$(cd "$T/.discovery/$I/baselines/requirements/$REQ_VER" && find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort)"
  expect_ok "approve requirements" P approve "$I" requirements "$REQ_VER" --hash "$REQ_HASH" --human "$HUMAN" --capacities product-owner --wording "Approved as written" --consequences "product-owner: requirements v fixed; changes reopen gate 2 and invalidate design" --receipt "$R"
  [ "$(cd "$T/.discovery/$I/baselines/requirements/$REQ_VER" && find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort)" = "$SNAP" ] || fail "approval changed a baseline file"
  grep -q "^| requirements/$REQ_VER | requirements | $REQ_VER | $REQ_HASH | approved |" "$T/.discovery/$I/MANIFEST.md" || fail "approval did not reference the aggregate hash"
}

direction_gate() {
  local ph
  fill drafts/03-options.md drafts/03-options.md
  sed -e 's/DEC-001/DEC-002/' -e 's/^- Human decision:$/- Human decision: Option A/' "$FIX/decisions/DEC-001.md" > "$T/.discovery/$I/decisions/DEC-002.md"
  expect_refused "a proposal with a filled human decision is rejected" "only pex.sh decide records a human decision" P propose "$I" DEC-002
  rm -f "$T/.discovery/$I/decisions/DEC-002.md"
  sed -e '/^### Option B/,/^### Defer/{/^### Defer/!d;}' "$FIX/decisions/DEC-001.md" | sed 's/DEC-001/DEC-003/' > "$T/.discovery/$I/decisions/DEC-003.md"
  expect_refused "a single-option proposal is rejected" "at least two viable options" P propose "$I" DEC-003
  rm -f "$T/.discovery/$I/decisions/DEC-003.md"

  fill decisions/DEC-001.md decisions/DEC-001.md
  expect_ok "propose DEC-001" P propose "$I" DEC-001
  ph="$(printf '%s' "$LAST" | tail -1)"
  expect_ok "options-review" P transition "$I" options-review --evidence "DEC-001 proposed"
  expect_refused "designing needs a decided direction" "still proposed" P transition "$I" designing --evidence x
  expect_refused "only the decision owner decides" "owned by architect" P decide "$I" DEC-001 --option "Option A - SQLite file" --human "$HUMAN" --capacity sponsor --wording "A" --reason r --hash "$ph" --consequences c --receipt "$R"
  expect_ok "decide DEC-001" P decide "$I" DEC-001 --option "Option A - SQLite file" --human "$HUMAN" --capacity architect --wording "Go with SQLite" --reason "saves stay fast as the list grows" --hash "$ph" --consequences "architect: storage fixed to SQLite; export keeps exit cheap" --receipt "$R"
  grep -q '^- Human decision:$' "$T/.discovery/$I/decisions/DEC-001.md" || fail "decide edited the immutable proposal section"
  grep -q '^- Human decision: Go with SQLite$' "$T/.discovery/$I/decisions/DEC-001.md" || fail "decide did not append the human's wording"
  expect_ok "designing" P transition "$I" designing --evidence "DEC-001 decided"
}

design_gate() {
  local dh
  for f in 04-system-design 05-data-and-risk; do fill "drafts/$f.md" "drafts/$f.md"; done
  fill drafts/adr/ADR-001.md drafts/adr/ADR-001.md
  if [ "${SENSITIVE:-0}" = "1" ]; then
    # A sensitive initiative may not mark abuse cases Not applicable.
    D="$T/.discovery/$I/drafts/05-data-and-risk.md"
    sed 's/^Not applicable: a single user on their own machine\.$/Bulk export could copy every customer record; export is limited to the data owner role and logged./' "$D" > "$D.new" && mv "$D.new" "$D"
    cp "$D" "$BASE/sensitive-05.md"
    sed 's/^Bulk export could copy.*/Not applicable: nobody else uses it./' "$BASE/sensitive-05.md" > "$D"
    expect_ok "freeze design with a skipped abuse section" P freeze "$I" design
    expect_refused "sensitive design cannot skip abuse cases" "may not be Not applicable" P transition "$I" design-review --evidence x
    cp "$BASE/sensitive-05.md" "$D"
  fi
  expect_ok "freeze design" P freeze "$I" design
  dh="$(printf '%s' "$LAST" | tail -1)"
  DES_VER="$(froze_ver)"
  expect_ok "design-review" P transition "$I" design-review --evidence "design $DES_VER"
  write_review design 001 independent-challenger "$dh" PASS "none" ""
  expect_refused "the requirements challenger cannot stand in for the architecture reviewer" "Reviewer-role must be architecture-reviewer" P transition "$I" design-approval --evidence x
  write_review design 001 architecture-reviewer "$dh" PASS "none" ""
  expect_ok "design-approval" P transition "$I" design-approval --evidence "reviewer PASS"
  expect_refused "residual risk must be accepted by its human owner first" "RISK-101 has not been accepted" P approve "$I" design "$DES_VER" --hash "$dh" --human "$HUMAN" --capacities architect,risk-owner --wording ok --consequences "architect: x; risk-owner: y" --receipt "$R"
  expect_refused "a risk is accepted only in its named capacity" "accepted in that capacity, not as architect" P risk accept "$I" RISK-101 --human "$HUMAN" --capacity architect --wording "fine" --receipt "$R"
  expect_ok "accept RISK-101" P risk accept "$I" RISK-101 --human "$HUMAN" --capacity risk-owner --wording "I accept losing links since the last export" --receipt "$R"
  grep -qE '^\| RISK-101 \| risk-owner \| accepted \| .* \| sha256:[0-9a-f]{64} \|$' "$T/.discovery/$I/MANIFEST.md" || fail "risk acceptance is not bound to the risk wording digest"
  DES_HASH="$dh"
}

approve_design() { # capacities consequences
  expect_ok "approve design" P approve "$I" design "$DES_VER" --hash "$DES_HASH" --human "$HUMAN" --capacities "$1" --wording "Design approved" --consequences "$2" --receipt "$R"
}

delivery_gate() {
  local lh
  expect_ok "slicing" P transition "$I" slicing --evidence "design approved"
  fill drafts/06-delivery-map.md drafts/06-delivery-map.md
  expect_ok "freeze delivery" P freeze "$I" delivery
  lh="$(printf '%s' "$LAST" | tail -1)"
  expect_ok "delivery-approval" P transition "$I" delivery-approval --evidence "delivery v001"
  expect_ok "product owner orders the slices" P approve "$I" delivery v001 --hash "$lh" --human "$HUMAN" --capacities product-owner --wording "Order approved" --consequences "product-owner: SLICE-001 goes first" --receipt "$R"
  printf '%s\n' "$LAST" | grep -q 'still required from: delivery-rep' || fail "delivery approval did not wait for the delivery representative's feasibility confirmation"
  expect_ok "delivery rep confirms feasibility" P approve "$I" delivery v001 --hash "$lh" --human "$HUMAN" --capacities delivery-rep --wording "Feasible as sliced" --consequences "delivery-rep: feasibility confirmed; estimates stay with execution" --receipt "$R"
  [ "$(sed -n 's/^Status: //p' "$T/.discovery/$I/MANIFEST.md")" = "slicing" ] || fail "approved delivery did not return to slicing for packet drafting"
}

ref() { # type → "vNNN sha256:..."
  local v
  v="$(sed -n "s/^Current-$1: //p" "$T/.discovery/$I/MANIFEST.md")"
  printf '%s %s' "$v" "$(grep "^| $1/$v | $1 | $v |" "$T/.discovery/$I/MANIFEST.md" | awk -F'|' '{ gsub(/ /, "", $5); print $5 }')"
}

write_packet() { # repository base-sha
  sed -e "s|__INITIATIVE__|$I|" -e "s|__REQ_REF__|$(ref requirements)|" -e "s|__DES_REF__|$(ref design)|" \
      -e "s|__DEL_REF__|$(ref delivery)|" -e "s|__REPOSITORY__|$1|" -e "s|__BASE_SHA__|$2|" \
      -e "s|__TKV__|v0.8.0|" -e "s|__TKC__|2540481a4bb0583f0d98d7eba5d10ef761290ab4|" \
      "$FIX/drafts/07-execution-handoff.md" > "$T/.discovery/$I/drafts/07-execution-handoff.md"
}

readiness_gate() { # pass
  local hh
  expect_ok "freeze handoff" P freeze "$I" handoff
  hh="$(printf '%s' "$LAST" | tail -1)"
  expect_ok "readiness-review" P transition "$I" readiness-review --evidence "packet frozen"
  write_review readiness "$1" independent-challenger "$hh" READY "none" ""
  expect_ok "handoff-approval" P transition "$I" handoff-approval --evidence "READY"
  HO_HASH="$hh"
}

# ==================================================================================
# Scenario 1 — solo greenfield, routine
# ==================================================================================
setup_target "$BASE/solo"
expect_ok "new initiative" P new "Reading list"
[ -f "$T/.discovery/$I/MANIFEST.md" ] || fail "initiative not created"
mkdir "$T/.discovery/.pex.lock"
export PEX_LOCK_WAIT=1
expect_refused "one writer at a time" "holds .*pex.lock" P transition "$I" discovery --evidence x
expect_ok "reads do not take the lock" P status "$I"
unset PEX_LOCK_WAIT
rmdir "$T/.discovery/.pex.lock"
ok "fresh initiative created from a plain-language title; state changes take a lock"

expect_refused "approval statuses are never entered by transition" "entered only by pex.sh approve" P transition "$I" requirements-approved --evidence "the analyst says it is fine"
expect_ok "discovery" P transition "$I" discovery --evidence "framing authorized"
expect_refused "an artifact is never a receipt" "never a receipt" P capacity "$I" --capacity sponsor --human "$HUMAN" --basis b --wording w --receipt "artifact:brief"
expect_refused "an unconfigured source is not a receipt" "not configured as a direct-human source" P capacity "$I" --capacity sponsor --human "$HUMAN" --basis b --wording w --receipt "email:inbox-1"
for f in 00-brief 01-stakeholders 02-requirements; do fill "drafts/$f.md" "drafts/$f.md"; done
fill evidence/SRC-001.md evidence/SRC-001.md
expect_ok "freeze before gate 1" P freeze "$I" requirements
expect_refused "review needs a completed gate 1" "Gate 1 incomplete" P transition "$I" requirements-review --evidence x
ok "receipts must be direct-human; gate 1 blocks review until framed"

gate1 routine none
expect_ok "record an assumption" P assumption add "$I" --text "Only one device is used" --validation-owner "$HUMAN"
expect_refused "only the validation owner closes an assumption" "not Sam Solo, the recorded validation owner" P assumption close "$I" A-001 --state validated --human "Analyst Agent" --receipt "$R"
expect_ok "validation owner closes it" P assumption close "$I" A-001 --state validated --human "$HUMAN" --receipt "$R"
expect_ok "open a blocking question" P question add "$I" --class blocking --gate 2 --text "Should duplicates be kept?" --answer-owner product-owner --resolution-owner lead --due "before requirements approval"
requirements_gate 1
expect_refused "blocking questions block approval" "blocking question\\(s\\) still open" P transition "$I" requirements-approval --evidence x
expect_refused "only the answer owner answers" "not the recorded product-owner" P question answer "$I" Q-001 --answer "keep one" --human "Analyst Agent" --receipt "$R"
expect_ok "answer Q-001" P question answer "$I" Q-001 --answer "Keep one row per URL" --human "$HUMAN" --receipt "$R"
ok "review loop: CHANGES_REQUESTED returns to the author, new candidate, findings closed by number"
approve_requirements
ok "requirements approved against the frozen aggregate hash; no baseline file changed"

chmod u+w "$T/.discovery/$I/baselines/requirements/$REQ_VER/artifacts/00-brief.md"
cp "$T/.discovery/$I/baselines/requirements/$REQ_VER/artifacts/00-brief.md" "$BASE/brief.bak"
printf 'tampered\n' >> "$T/.discovery/$I/baselines/requirements/$REQ_VER/artifacts/00-brief.md"
expect_refused "tampering with an approved baseline is detected" "changed after freezing" P verify-bundle "$I" requirements "$REQ_VER"
cp "$BASE/brief.bak" "$T/.discovery/$I/baselines/requirements/$REQ_VER/artifacts/00-brief.md"
chmod a-w "$T/.discovery/$I/baselines/requirements/$REQ_VER/artifacts/00-brief.md"
expect_ok "restored bundle verifies" P verify-bundle "$I" requirements "$REQ_VER"
ok "frozen baselines are hash-verified; tampering is refused"

direction_gate
ok "options need two viable paths and an empty human decision; only the owner decides; proposal stays immutable"
design_gate
approve_design "architect,risk-owner" "architect: SQLite and CLI fixed; risk-owner: RISK-101 accepted"
ok "design approved only after independent architecture PASS and human risk acceptance"
delivery_gate
write_packet "none (new repository)" none
readiness_gate 001
CFG="$T/.discovery/pex.config"
cp "$CFG" "$BASE/pex.config.bak"
sed 's/^receipt_sources=.*/receipt_sources=user-turn,git-commit/' "$BASE/pex.config.bak" > "$CFG"
expect_refused "policy edits after confirmation stop approvals" "changed since I-001's data handling policy was confirmed" P approve "$I" handoff v001 --hash "$HO_HASH" --human "$HUMAN" --capacities product-owner --wording "Hand it off" --consequences "product-owner: x" --receipt "$R"
expect_ok "sponsor re-confirms the unchanged initiative policy against the new project config" P policy "$I" --human "$HUMAN" --receipt "$R"
expect_ok "approve handoff" P approve "$I" handoff v001 --hash "$HO_HASH" --human "$HUMAN" --capacities product-owner --wording "Hand it off" --consequences "product-owner: SLICE-001 is fixed for execution" --receipt "$R"
[ "$(sed -n 's/^Status: //p' "$T/.discovery/$I/MANIFEST.md")" = "ready" ] || fail "handoff approval did not reach ready"
grep -qE '^Coverage: handoff v001 sha256:[0-9a-f]+: stage=handoff ' "$T/.discovery/$I/MANIFEST.md" || fail "coverage counts not recorded at approval: $(grep '^Coverage:' "$T/.discovery/$I/MANIFEST.md")"
ok "solo greenfield reaches ready without invented stakeholders; coverage recorded; policy drift is caught"

expect_ok "map TASK-001" P map "$I" TASK-001
for s in '^## Goal' '^\*\*Simplest version considered:\*\*' '^\*\*Blast radius:\*\*' '^## Acceptance criteria' \
         '^### Acceptance criteria ledger' '^## Constraints' '^## Files in scope' '^## New permissions required' \
         '^## Decisions log' '^## Open questions' '^\*\*Task class:\*\*'; do
  printf '%s\n' "$LAST" | grep -qE "$s" || fail "mapping lacks agent-toolkit section /$s/"
done
printf '%s\n' "$LAST" | grep -q 'execution planner owns file scope' || fail "mapping supplied file scope"
[ "$(printf '%s\n' "$LAST" | grep -c '^| AC[0-9] | \[ \] | | |$')" = "3" ] || fail "mapping ledger rows do not match the three criteria"
ok "handoff maps deterministically into every agent-toolkit state section except file scope"

expect_refused "export needs the committed initiative" "commit the initiative first" P export "$I"
git -C "$T" add ".discovery/$I/baselines" >/dev/null && git -C "$T" commit -qm "baselines only" >/dev/null
expect_refused "committed baselines without the approvals are not enough" "commit the initiative first" P export "$I"
git -C "$T" add -A >/dev/null && git -C "$T" commit -qm "approved initiative" >/dev/null
expect_ok "export" P export "$I"
printf '%s\n' "$LAST" | grep -q "^Aggregate-hash: $HO_HASH$" || fail "export does not name the approved handoff hash"
printf '%s\n' "$LAST" | grep -q "^Git-commit: $(git -C "$T" rev-parse HEAD)$" || fail "export does not give the git reference"
ok "export gives a git reference to the committed approvals and hash-verified handoff bundle"

expect_refused "profile is fixed once requirements are approved" "material change" P profile "$I" --profile standard --triggers none --rationale "bigger now" --human "$HUMAN" --receipt "$R"
expect_refused "policy values are fixed once requirements are approved" "material change" P policy "$I" --human "$HUMAN" --receipt "$R" --prohibited "secrets,credentials,personal-data,payment-data,confidential-marked,customer-names"
expect_refused "impact on a gate-2 node cannot reopen only gate 6" "FR-001 is owned by gate 2" P invalidate "$I" --from-gate 6 --impact FR-001 --reason x --human "$HUMAN" --receipt "$R"
expect_refused "impact ids must exist" "FR-999 does not exist" P invalidate "$I" --from-gate 2 --impact FR-999 --reason x --human "$HUMAN" --receipt "$R"
expect_refused "only the answer owner or sponsor reopens a question" "not the recorded product-owner" P question reopen "$I" Q-001 --reason "new evidence" --evidence SRC-001 --human "Analyst Agent" --receipt "$R"
expect_ok "reopen Q-001 on new evidence" P question reopen "$I" Q-001 --reason "duplicates matter for sync" --evidence "SRC-001 follow-up" --human "$HUMAN" --receipt "$R"
grep -q 'earlier answer: Keep one row per URL' "$T/.discovery/$I/MANIFEST.md" || fail "reopen lost the earlier answer"
expect_refused "a reopened blocking question stops export" "blocking question" P export "$I"
ok "post-approval profile/policy changes, impact gates, and reopened questions force the owning gate back open"

# --- supersession ------------------------------------------------------------------
OLD_REQ_MANIFEST="$(shasum -a 256 "$T/.discovery/$I/baselines/requirements/$REQ_VER/MANIFEST.md")"
expect_refused "only the authorized human reopens approvals" "may reopen approved baselines" P invalidate "$I" --from-gate 2 --impact FR-001 --reason "new rule" --human "Some Agent" --receipt "$R"
expect_ok "invalidate from gate 2" P invalidate "$I" --from-gate 2 --impact "BR-001,FR-001,SLICE-001,TASK-001" --reason "Sam wants tags after all" --human "$HUMAN" --receipt "$R"
M="$T/.discovery/$I/MANIFEST.md"
[ "$(sed -n 's/^Status: //p' "$M")" = "requirements-rework" ] || fail "supersession did not return to the earliest impacted gate"
for t in requirements design delivery handoff; do
  grep -q "^| $t/v00[0-9] | $t | v00[0-9] | sha256:[0-9a-f]* | invalidated |" "$M" || fail "$t approval not invalidated"
done
[ "$(shasum -a 256 "$T/.discovery/$I/baselines/requirements/$REQ_VER/MANIFEST.md")" = "$OLD_REQ_MANIFEST" ] || fail "supersession changed the old baseline"
grep -q '| Approved as written |' "$M" || fail "original approval wording was lost"
expect_ok "old baseline still verifies" P verify-bundle "$I" requirements "$REQ_VER"
expect_refused "stale artifacts cannot be exported" "export needs status ready" P export "$I"
expect_refused "design cannot be frozen while requirements are reopened" "frozen by its author from status: designing design-rework \\(current: requirements-rework\\)" P freeze "$I" design
ok "supersession: old baseline and human wording unchanged, approvals invalidated, earliest gate reopened, export blocked"

# ==================================================================================
# Scenario 2 — brownfield integration, standard, drift and packet-only refresh
# ==================================================================================
APP="$BASE/app"
mkdir -p "$APP" && git -C "$APP" init -q && git -C "$APP" config user.email t@example.test && git -C "$APP" config user.name t
printf 'v1\n' > "$APP/service.txt" && git -C "$APP" add -A && git -C "$APP" commit -qm base
APP_SHA="$(git -C "$APP" rev-parse HEAD)"

setup_target "$BASE/brownfield"
expect_ok "new" P new "Brownfield integration"
expect_ok "discovery" P transition "$I" discovery --evidence "framing authorized"
expect_ok "pin repository" P repo "$I" --repository "$APP" --base-sha "$APP_SHA"
expect_refused "unknown commit is refused" "does not exist" P repo "$I" --repository "$APP" --base-sha 0123456789012345678901234567890123456789
gate1 standard none
requirements_gate 1
approve_requirements
direction_gate
design_gate
approve_design "architect,risk-owner" "architect: fixed; risk-owner: RISK-101 accepted"
delivery_gate
write_packet "$APP" "$APP_SHA"
readiness_gate 001
expect_ok "approve handoff" P approve "$I" handoff v001 --hash "$HO_HASH" --human "$HUMAN" --capacities product-owner --wording "Go" --consequences "product-owner: packet fixed" --receipt "$R"
git -C "$T" add -A >/dev/null && git -C "$T" commit -qm baselines >/dev/null
expect_ok "export before drift" P export "$I"
ok "brownfield reaches ready pinned to the execution repository SHA"

printf 'v2\n' > "$APP/service.txt" && git -C "$APP" commit -qam drift
expect_refused "drift is detected" "DRIFT" P check-drift "$I"
expect_refused "stale SHA cannot be exported" "repository drift" P export "$I"
expect_refused "a rejection must cite the export it rejects" "must cite the exported reference" P reject "$I" --route readiness-rework --reason "base SHA is stale" --source "agent-toolkit planner T-014"
expect_ok "execution rejects the packet" P reject "$I" --route readiness-rework --reason "base SHA is stale" --source "agent-toolkit planner T-014 at $(git -C "$T" rev-parse HEAD)"
expect_refused "rejected packet cannot be exported" "export needs status ready" P export "$I"
expect_refused "map reads only an authorized packet" "map reads only an authorized packet" P map "$I" TASK-001
expect_refused "packet-only route cannot reopen another gate" "routed to readiness-rework" P invalidate "$I" --from-gate 4 --impact ADR-001 --reason x --human "$HUMAN" --receipt "$R"
expect_ok "readiness-rework" P transition "$I" readiness-rework --evidence "no approved outcome, constraint or interface affected by service.txt"
write_packet "$APP" "$(git -C "$APP" rev-parse HEAD)"
expect_ok "freeze refreshed packet" P freeze "$I" handoff
HH2="$(printf '%s' "$LAST" | tail -1)"
expect_ok "readiness-review v002" P transition "$I" readiness-review --evidence "packet-only refresh"
write_review readiness 002 independent-challenger "$HH2" READY "none" ""
expect_ok "handoff-approval v002" P transition "$I" handoff-approval --evidence READY
expect_ok "reauthorize" P approve "$I" handoff v002 --hash "$HH2" --human "$HUMAN" --capacities product-owner --wording "Refreshed packet OK" --consequences "product-owner: new base SHA accepted" --receipt "$R"
git -C "$T" add -A >/dev/null && git -C "$T" commit -qm refresh >/dev/null
expect_ok "export refreshed packet" P export "$I"
printf '%s\n' "$LAST" | grep -q "handoff/v002" || fail "export did not use the refreshed packet"
ok "repository drift rejects the packet; packet-only refresh creates and reauthorizes a new candidate"

# ==================================================================================
# Scenario 3 — sensitive: floor, missing accountable owner, fail-closed handoff
# ==================================================================================
setup_target "$BASE/sensitive"
expect_ok "new" P new "Customer data workflow"
expect_ok "discovery" P transition "$I" discovery --evidence "framing authorized"
expect_ok "record sponsor" P capacity "$I" --capacity sponsor --human "$HUMAN" --basis "team lead" --wording "I sponsor this" --receipt "$R"
expect_refused "objective triggers set a floor" "set a floor" P profile "$I" --profile standard --triggers customer-data --rationale "looks small" --human "$HUMAN" --receipt "$R"
expect_ok "sensitive profile" P profile "$I" --profile sensitive --triggers customer-data --rationale "customer records" --human "$HUMAN" --receipt "$R"
expect_refused "cannot downgrade while the trigger remains" "set a floor" P profile "$I" --profile routine --triggers customer-data --rationale x --human "$HUMAN" --receipt "$R" --narrowed-scope x
expect_ok "ask for the data owner" P question add "$I" --class blocking --gate 2 --text "Who owns customer data use and retention?" --answer-owner data-owner --resolution-owner lead --due "before requirements review"
expect_ok "block" P transition "$I" blocked:stakeholder --question Q-001 --evidence "no authorized data owner available"
expect_refused "blocked initiatives do not move forward" "blocked:stakeholder" P transition "$I" requirements-review --evidence x
expect_refused "the requester cannot answer as data owner" "not the recorded data-owner" P question answer "$I" Q-001 --answer "I will" --human "$HUMAN" --receipt "$R"
expect_refused "unblock needs the authorized answer" "still open" P unblock "$I" --evidence x
ok "sensitive: triggers cannot be downgraded; a missing accountable owner keeps it blocked"

expect_ok "authorized data owner recorded" P capacity "$I" --capacity data-owner --human "Dana Data" --basis "company data protection owner" --wording "I own customer data decisions" --receipt "user-turn:test-session/msg-9"
expect_ok "data owner answers" P question answer "$I" Q-001 --answer "Dana Data owns it" --human "Dana Data" --receipt "user-turn:test-session/msg-9"
expect_ok "unblock" P unblock "$I" --evidence "Q-001 answered by the data owner"
[ "$(sed -n 's/^Status: //p' "$T/.discovery/$I/MANIFEST.md")" = "discovery" ] || fail "unblock did not restore the earlier status"
for c in product-owner architect risk-owner delivery-rep; do
  expect_ok "record $c" P capacity "$I" --capacity "$c" --human "$HUMAN" --basis "delegated by the organization" --wording "yes" --receipt "$R"
done
expect_ok "policy" P policy "$I" --human "$HUMAN" --receipt "$R"
expect_ok "frame" P frame "$I" --human "$HUMAN" --wording "worth discovering" --receipt "$R"
expect_ok "privacy specialist required" P specialist require "$I" --area privacy --required-by policy
requirements_gate 0
expect_ok "requirements-approval" P transition "$I" requirements-approval --evidence "PASS"
expect_refused "required specialist consultation blocks approval" "specialist consultation not recorded" P approve "$I" requirements "$REQ_VER" --hash "$REQ_HASH" --human "$HUMAN" --capacities product-owner --wording ok --consequences "product-owner: x" --receipt "$R"
expect_ok "privacy consultation recorded" P specialist record "$I" --area privacy --human "Pat Privacy" --receipt "user-turn:test-session/msg-12"
expect_ok "approve requirements" P approve "$I" requirements "$REQ_VER" --hash "$REQ_HASH" --human "$HUMAN" --capacities product-owner --wording ok --consequences "product-owner: fixed" --receipt "$R"
direction_gate
SENSITIVE=1 design_gate
expect_ok "architect approves" P approve "$I" design "$DES_VER" --hash "$DES_HASH" --human "$HUMAN" --capacities architect,risk-owner --wording ok --consequences "architect: x; risk-owner: y" --receipt "$R"
printf '%s\n' "$LAST" | grep -q 'still required from: data-owner' || fail "sensitive design approval did not wait for the data owner"
expect_ok "data owner approves" P approve "$I" design "$DES_VER" --hash "$DES_HASH" --human "Dana Data" --capacities data-owner --wording "Data handling approved" --consequences "data-owner: retention and access fixed" --receipt "user-turn:test-session/msg-15"
delivery_gate
write_packet "none (new repository)" none
readiness_gate 001
expect_refused "sensitive handoff is fail-closed" "fail-closed in this release" P approve "$I" handoff v001 --hash "$HO_HASH" --human "$HUMAN" --capacities product-owner --wording go --consequences "product-owner: x" --receipt "$R"
ok "sensitive: every named owner approves, specialist recorded, handoff authorization stays fail-closed"

printf '\nlifecycle: all checks passed (%s)\n' "$PASSED"
