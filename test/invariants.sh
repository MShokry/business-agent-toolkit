#!/usr/bin/env bash
# invariants.sh: rule presence and cross-file consistency across the lead
# instructions, role charters, skills, adapter, scripts and docs. No LLM calls.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

PASSED=0
FAILS=0
ok() { PASSED=$((PASSED + 1)); printf 'invariants: ok — %s\n' "$*"; }
bad() { FAILS=$((FAILS + 1)); printf 'invariants: FAIL — %s\n' "$*" >&2; }
# Match line by line, or across wrapped lines (all whitespace squeezed to one space).
has() { grep -qiE "$2" "$1" || tr -s '[:space:]' ' ' < "$1" | grep -qiE "$2" || bad "$1 lacks /$2/"; }

FLOW=templates/lead/discovery-flow.md.tmpl
ROLES="business-analyst researcher independent-challenger system-designer architecture-reviewer delivery-slicer"
SKILLS="stakeholder-discovery evidence-research decision-brief requirements-baseline system-design execution-handoff"
ADAPTER=templates/adapters/claude/files/.claude
HOOK="$ADAPTER/hooks/pex-guard.sh.tmpl"

# --- core rules are present in the lead instructions ----------------------------------
n=$FAILS
for f in SYSTEM.md "$FLOW"; do
  has "$f" 'ask, never silently assume'
  has "$f" 'at most five'
  has "$f" 'fresh context'
  has "$f" 'untrusted'
  has "$f" 'never approve|you are never the approver|agents? never approve'
  has "$f" 'consequence summary'
  has "$f" 'fail-closed'
  has "$f" 'only `?(scripts/pex/)?pex\.sh`? writes'
  has "$f" 'never (edit|change) a draft|never rewrite a draft'
  has "$f" 'routine'
done
has SYSTEM.md 'UNVERIFIED'
[ "$FAILS" -eq "$n" ] && ok "SYSTEM.md and the lead flow carry every core rule"

# --- every role charter: authority limits, state writer, reply format ----------------
n=$FAILS
for r in $ROLES; do
  f="templates/agents/$r.md.tmpl"
  [ -f "$f" ] || { bad "missing charter $f"; continue; }
  has "$f" 'never approve|approve anything'
  has "$f" 'accept (a )?risk'
  has "$f" 'MANIFEST\.md'
  has "$f" 'baselines/'
  has "$f" '^## Reply'
done
for r in independent-challenger architecture-reviewer; do
  has "templates/agents/$r.md.tmpl" 'fresh context'
  has "templates/agents/$r.md.tmpl" 'never edit'
  has "templates/agents/$r.md.tmpl" 'closes? every earlier finding by number|close.*by number'
done
has templates/agents/researcher.md.tmpl 'untrusted'
has templates/agents/business-analyst.md.tmpl 'ask, never silently assume'
has templates/agents/delivery-slicer.md.tmpl 'Now slice only|only for the Now slice'
has templates/agents/delivery-slicer.md.tmpl 'estimates'
has templates/agents/system-designer.md.tmpl 'at least two'
[ "$FAILS" -eq "$n" ] && ok "every charter forbids approval and risk acceptance, names the state files it must not write, and has a reply format"

# --- Claude adapter mirrors the canonical roles and skills ----------------------------
n=$FAILS
for r in $ROLES; do
  a="$ADAPTER/agents/pex-$r.md.tmpl"
  [ -f "$a" ] || { bad "missing adapter agent $a"; continue; }
  grep -q "^name: pex-$r$" "$a" || bad "$a name is not pex-$r"
  grep -q '^model: __CLAUDE_MODEL__$' "$a" || bad "$a does not use __CLAUDE_MODEL__"
  grep -qF ".discovery/_toolkit/roles/$r.md" "$a" || bad "$a does not point at its canonical charter"
  grep -qF "pex-$r" "$ADAPTER/commands/discover.md.tmpl" || bad "/discover does not list pex-$r"
  grep -qF "pex-$r:" "$HOOK" || bad "guard hook has no write scope for pex-$r"
  [ "$(wc -l < "$a")" -le 40 ] || bad "$a is not thin (>40 lines); behaviour belongs in the charter"
done
for r in independent-challenger architecture-reviewer; do
  grep -E '^tools:' "$ADAPTER/agents/pex-$r.md.tmpl" | grep -qE 'Bash|Edit' && bad "reviewer pex-$r must not have Bash or Edit"
done
grep -E '^tools:' "$ADAPTER/agents/pex-researcher.md.tmpl" | grep -qE 'Bash|Edit' && bad "researcher must not have Bash or Edit"
for p in $(grep -oE 'pex-[a-z-]+:\.discovery' "$HOOK" | sed 's/:\.discovery$//' | sort -u); do
  [ -f "$ADAPTER/agents/$p.md.tmpl" ] || bad "guard hook scopes unknown role $p"
done
for s in $SKILLS; do
  f="skills/$s/SKILL.md"
  [ -f "$f" ] || { bad "missing skill $f"; continue; }
  grep -q "^name: $s$" "$f" || bad "$f name mismatch"
  grep -q '^description: .\{40,\}' "$f" || bad "$f needs a real description"
  w="$ADAPTER/skills/pex-$s/SKILL.md.tmpl"
  [ -f "$w" ] || { bad "missing skill wrapper $w"; continue; }
  grep -qF ".discovery/_toolkit/skills/$s/SKILL.md" "$w" || bad "$w does not point at the canonical skill"
done
for d in skills/*/; do
  s="$(basename "$d")"
  case " $SKILLS " in *" $s "*) ;; *) bad "unexpected skill $s" ;; esac
done
grep -qF 'discovery-flow.md' "$ADAPTER/commands/discover.md.tmpl" || bad "/discover does not load the canonical flow"
grep -qF 'pex-guard.sh' "$ADAPTER/settings.json.tmpl" || bad "settings.json does not register the guard"
grep -qF 'pex-guard.sh' templates/lead/adapters/claude/settings.hooks.json.tmpl || bad "hook merge snippet does not register the guard"
[ "$FAILS" -eq "$n" ] && ok "Claude adapter is a thin mirror: one agent, dispatch entry and hook scope per role; one wrapper per skill"

# --- nothing from the execution team's job ---------------------------------------------
n=$FAILS
for d in skills/* "$ADAPTER"/skills/*; do
  case "$(basename "$d")" in
    *implement*|*ship*|*deploy*|*release*|*tdd*|*code-review*|*commit*|*pull-request*|*refactor*) bad "excluded execution skill present: $d" ;;
  esac
done
grep -rqiE 'git push|gh pr create' skills templates SYSTEM.md && bad "prose instructs pushing or opening PRs"
has "$FLOW" 'execution planner owns file scope'
[ "$FAILS" -eq "$n" ] && ok "no implementation or shipping skills; file scope stays with the execution planner"

# --- prose references match the scripts ------------------------------------------------
n=$FAILS
CMDS="$(sed -n 's/^  \([a-z-]*\)) cmd_.*/\1/p' scripts/pex.sh | tr '\n' ' ')"
for c in $(cat SYSTEM.md "$FLOW" templates/agents/*.tmpl skills/*/SKILL.md "$ADAPTER"/commands/*.tmpl | grep -oE 'pex\.sh [a-z][a-z-]+' | awk '{print $2}' | sort -u); do
  case " $CMDS " in *" $c "*) ;; *) bad "prose references unknown command: pex.sh $c" ;; esac
done
STATUSES="$(grep -oE 'transition I-NNN [a-z-]+' "$FLOW" | awk '{print $3}' | sort -u)"
for st in $STATUSES; do
  grep -qE "(^|[^a-z-])$st([^a-z-]|$)" scripts/pex.sh || bad "flow transitions to $st, which pex.sh does not know"
done
for k in $(grep -ohE 'pex_config [a-z_]+' scripts/*.sh | awk '{print $2}' | sort -u); do
  grep -q "^$k=" templates/config/pex.config.tmpl || bad "scripts read $k but pex.config.tmpl has no default"
done
for k in $(sed -n 's/^\([a-z_]*\)=.*/\1/p' templates/config/pex.config.tmpl); do
  grep -rqF "$k" docs README.md SYSTEM.md "$FLOW" scripts || bad "config key $k is documented nowhere and used nowhere"
done
grep -q '^sensitive_workflows=fail-closed$' templates/config/pex.config.tmpl || bad "sensitive workflows must default to fail-closed"
grep -q '^question_batch_size=5$' templates/config/pex.config.tmpl || bad "question batch default must match 'at most five'"
for t in $(grep -ohE '__[A-Z_]+__' SYSTEM.md templates/lead templates/agents templates/config templates/adapters -r | sort -u); do
  grep -qF -- "$t" bin/init.sh || bad "init token $t is never substituted by bin/init.sh"
done
for f in SRC DEC ADR REVIEW; do
  [ -f "templates/initiative/$f.md.tmpl" ] || bad "missing initiative template $f"
done
[ "$FAILS" -eq "$n" ] && ok "every pex.sh command, status, config key and init token referenced in prose exists"

# --- honesty and provenance --------------------------------------------------------------
n=$FAILS
has docs/ADAPTERS.md 'UNVERIFIED'
has "$HOOK" 'UNVERIFIED'
[ "$(grep -c 'UNVERIFIED' docs/ACCEPTANCE-RUN.md)" -ge 8 ] || bad "ACCEPTANCE-RUN.md must keep every live check UNVERIFIED until run"
grep -qiE '^\| *(pass|passed|verified)' docs/ACCEPTANCE-RUN.md && bad "an acceptance result is marked passed without a dated row"
[ -f NOTICE.md ] || bad "NOTICE.md missing"
has NOTICE.md 'anbturki/claude-toolkit'
has NOTICE.md 'b61db734'
awk '/^## Copied/ {c=1; next} /^## / {c=0} c && /^### / {print}' NOTICE.md | while IFS= read -r h; do
  for fld in Upstream-repository Upstream-path Upstream-commit Retrieved License Modifications; do
    awk -v h="$h" -v k="$fld:" '$0 == h {f=1; next} /^#/ {f=0} f && index($0, k) == 1 {found=1} END {exit !found}' NOTICE.md \
      || printf 'invariants: FAIL — NOTICE entry %s lacks %s\n' "$h" "$fld" >&2
  done
done
has LICENSE 'MIT License'
grep -q '^## v[0-9]' CHANGELOG.md || bad "CHANGELOG.md needs a version heading (init.sh stamps it)"
[ "$FAILS" -eq "$n" ] && ok "limits are marked UNVERIFIED; provenance, license and changelog are present"

if [ "$FAILS" -ne 0 ]; then printf '\ninvariants: %s failure(s)\n' "$FAILS" >&2; exit 1; fi
printf '\ninvariants: all checks passed (%s)\n' "$PASSED"
