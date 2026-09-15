#!/usr/bin/env bash
# smoke.sh: scaffolder and guard hook. No network, no LLM calls.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/bin/init.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pex-smoke.XXXXXX")"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

PASSED=0
ok() { PASSED=$((PASSED + 1)); printf 'smoke: ok — %s\n' "$*"; }
fail() { printf 'smoke: FAIL — %s\n' "$*" >&2; exit 1; }
empty_dir() { [ -z "$(ls -A "$1")" ]; }

# --- refusals before any write --------------------------------------------------------
T="$WORK/target"; mkdir -p "$T"
bash "$INIT" --target "$WORK/missing" --project-name X --adapter claude >/dev/null 2>&1 && fail "missing target accepted"
bash "$INIT" --target "$T" --project-name X >/dev/null 2>&1 && fail "missing adapter accepted"
bash "$INIT" --target "$T" --adapter claude >/dev/null 2>&1 && fail "missing project name accepted"
for a in codex opencode nope; do
  bash "$INIT" --target "$T" --project-name X --adapter claude --adapter "$a" >/dev/null 2>&1 && fail "adapter $a accepted"
done
bash "$INIT" --target "$ROOT" --project-name X --adapter claude >/dev/null 2>&1 && fail "self-target accepted"
empty_dir "$T" || fail "a refused run wrote files: $(ls -A "$T")"
ok "missing target/adapter/name, unimplemented adapters, and self-target refused before any write"

# --- fresh scaffold -------------------------------------------------------------------
out="$(bash "$INIT" --target "$T" --project-name "Acme | Billing & Co" --adapter claude 2>&1)" || fail "fresh scaffold failed: $out"
for f in \
  .discovery/pex.config .discovery/.toolkit-version \
  .discovery/_toolkit/SYSTEM.md .discovery/_toolkit/discovery-flow.md \
  .discovery/_toolkit/adapters/claude/settings.hooks.json \
  .discovery/_toolkit/templates/initiative/MANIFEST.md \
  .discovery/_toolkit/templates/initiative/SRC.md \
  scripts/pex/pex.sh scripts/pex/lib.sh scripts/pex/nodes.awk scripts/pex/trace.awk \
  scripts/pex/verify-evidence.sh \
  .claude/commands/discover.md .claude/settings.json .claude/hooks/pex-guard.sh; do
  [ -f "$T/$f" ] || fail "scaffold did not write $f"
done
for r in business-analyst researcher independent-challenger system-designer architecture-reviewer delivery-slicer; do
  [ -f "$T/.discovery/_toolkit/roles/$r.md" ] || fail "missing charter $r"
  [ -f "$T/.claude/agents/pex-$r.md" ] || fail "missing Claude agent pex-$r"
done
for s in stakeholder-discovery evidence-research decision-brief requirements-baseline system-design execution-handoff; do
  [ -f "$T/.discovery/_toolkit/skills/$s/SKILL.md" ] || fail "missing skill $s"
  [ -f "$T/.claude/skills/pex-$s/SKILL.md" ] || fail "missing Claude skill wrapper pex-$s"
done
[ -x "$T/.claude/hooks/pex-guard.sh" ] || fail "guard hook not executable"
[ -x "$T/scripts/pex/pex.sh" ] || fail "pex.sh not executable"
[ -z "$(find "$T" -name '*.tmpl')" ] || fail ".tmpl suffix left behind"
ok "fresh scaffold writes the lead flow, charters, skills, templates, scripts and Claude adapter"

INIT_TOKENS='__(PROJECT_NAME|CLAUDE_MODEL|ADAPTERS)__'
left="$(grep -rlE "$INIT_TOKENS" "$T" || true)"
[ -z "$left" ] || fail "init tokens left in: $left"
left="$(grep -rlE '__ALLOWED_PROVIDERS__|__AGENT_TOOLKIT_(VERSION|COMMIT)__' "$T" | grep -vE '/_toolkit/templates/initiative/|/scripts/pex/' || true)"
[ -z "$left" ] || fail "provider/toolkit tokens left outside initiative templates and scripts: $left"
grep -q '__ALLOWED_PROVIDERS__' "$T/.discovery/_toolkit/templates/initiative/MANIFEST.md" \
  || fail "initiative template tokens were substituted at init time (must stay for pex.sh new)"
for s in "$ROOT"/scripts/*; do
  cmp -s "$s" "$T/scripts/pex/$(basename "$s")" || fail "scripts/pex/$(basename "$s") differs from the toolkit source (scripts must be copied verbatim)"
done
grep -qF 'Acme | Billing & Co' "$T/.discovery/_toolkit/discovery-flow.md" || fail "project name with | and & not substituted literally"
grep -q '^allowed_providers=anthropic$' "$T/.discovery/pex.config" || fail "claude default provider not anthropic"
grep -q '^model: inherit$' "$T/.claude/agents/pex-researcher.md" || fail "default Claude model not inherit"
grep -q '^adapters: claude$' "$T/.discovery/.toolkit-version" || fail "stamp missing adapters"
ok "no leftover init tokens; initiative tokens deferred to pex.sh new; values with | and & substituted literally"

# --- re-run is safe -------------------------------------------------------------------
printf '\n# local edit\n' >> "$T/.discovery/_toolkit/SYSTEM.md"
before="$(cat "$T/.discovery/.toolkit-version")"
out="$(bash "$INIT" --target "$T" --project-name Other --adapter claude 2>&1)" || fail "re-run failed"
printf '%s' "$out" | grep -q 'done — 0 written' || fail "re-run wrote files: $(printf '%s' "$out" | grep 'wrote' | head -3)"
tail -1 "$T/.discovery/_toolkit/SYSTEM.md" | grep -q '# local edit' || fail "local edit lost"
[ "$before" = "$(cat "$T/.discovery/.toolkit-version")" ] || fail "stamp rewritten"
grep -q 'Acme' "$T/.discovery/_toolkit/discovery-flow.md" || fail "re-run changed rendered values"
ok "re-run skips every existing file and preserves local edits and the stamp"

T2="$WORK/existing"; mkdir -p "$T2/.claude"
printf '{"permissions":{}}\n' > "$T2/.claude/settings.json"
out="$(bash "$INIT" --target "$T2" --project-name Y --adapter claude --claude-model sonnet --allowed-providers "anthropic,internal" 2>&1)" || fail "scaffold into existing project failed"
[ "$(cat "$T2/.claude/settings.json")" = '{"permissions":{}}' ] || fail "existing settings.json overwritten"
printf '%s' "$out" | grep -q 'guard hook is NOT registered' || fail "no warning for unregistered hook"
grep -q '^model: sonnet$' "$T2/.claude/agents/pex-system-designer.md" || fail "--claude-model ignored"
grep -q '^allowed_providers=anthropic,internal$' "$T2/.discovery/pex.config" || fail "--allowed-providers ignored"
ok "existing settings.json preserved with a merge warning; model and provider flags honoured"

# --- pex.sh new picks up current policy -----------------------------------------------
( cd "$T" && git init -q . && sed 's/^allowed_providers=.*/allowed_providers=local-only/' .discovery/pex.config > .discovery/pex.config.new \
  && mv .discovery/pex.config.new .discovery/pex.config && bash scripts/pex/pex.sh new "Smoke initiative" >/dev/null ) || fail "pex.sh new failed in scaffold"
grep -q 'local-only' "$T/.discovery/I-001/MANIFEST.md" || fail "new initiative did not use the current pex.config allowed_providers"
ok "a new initiative takes its data policy from the current pex.config"

# --- guard hook -----------------------------------------------------------------------
HOOK="$T/.claude/hooks/pex-guard.sh"
I="$T/.discovery/I-001"
mkdir -p "$I/decisions" "$I/reviews"
printf '| DEC-001 | 3 | architect | proposed | sha256:x | none |\n' >> "$I/MANIFEST.md"
: > "$I/reviews/requirements-001.md"; : > "$I/reviews/requirements-002.md"
ln -sf .discovery/I-001/MANIFEST.md "$T/notes.md"

json_write() { # tool path [agent]
  local agent=""
  [ -n "${3:-}" ] && agent=",\"agent_type\":\"$3\""
  printf '{"session_id":"s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"file_path":"%s","content":"x"}%s}' "$T" "$1" "$2" "$agent"
}
json_bash() { # command [agent]
  local agent=""
  [ -n "${2:-}" ] && agent=",\"agent_type\":\"$2\""
  printf '{"session_id":"s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}%s}' "$T" "$1" "$agent"
}
expect() { # want-exit description json
  local code
  printf '%s' "$3" | CLAUDE_PROJECT_DIR="$T" bash "$HOOK" >/dev/null 2>"$WORK/hook.err"
  code=$?
  [ "$code" -eq "$1" ] || fail "hook ($MODE): $2 — expected exit $1, got $code: $(cat "$WORK/hook.err")"
}

hook_cases() {
  expect 2 "lead Write MANIFEST.md" "$(json_write Write "$I/MANIFEST.md")"
  expect 2 "Edit via relative path with .." "$(json_write Edit ".discovery/I-001/drafts/../MANIFEST.md")"
  expect 2 "Write into baselines" "$(json_write Write "$I/baselines/requirements/v001/MANIFEST.md")"
  expect 2 "MultiEdit a proposed decision" "$(json_write MultiEdit "$I/decisions/DEC-001.md")"
  expect 0 "Write an unproposed decision draft" "$(json_write Write "$I/decisions/DEC-002.md")"
  expect 2 "Edit a closed review pass" "$(json_write Edit "$I/reviews/requirements-001.md")"
  expect 2 "lead (no agent_type) Write the next review pass" "$(json_write Write "$I/reviews/requirements-003.md")"
  expect 0 "independent-challenger Write the next review pass" "$(json_write Write "$I/reviews/requirements-003.md" pex-independent-challenger)"
  expect 2 "architecture-reviewer Write a requirements review pass" "$(json_write Write "$I/reviews/requirements-003.md" pex-architecture-reviewer)"
  printf 'review_write_requires_agent_type=no\n' >> "$T/.discovery/pex.config"
  expect 0 "review_write_requires_agent_type=no falls back to open review writes" "$(json_write Write "$I/reviews/requirements-003.md")"
  grep -v '^review_write_requires_agent_type=no$' "$T/.discovery/pex.config" > "$WORK/pex.config.tmp" && mv "$WORK/pex.config.tmp" "$T/.discovery/pex.config"
  expect 2 "Write the provenance stamp" "$(json_write Write "$T/.discovery/.toolkit-version")"
  expect 2 "Write project policy pex.config" "$(json_write Write "$T/.discovery/pex.config")"
  expect 2 "Edit Claude settings.json" "$(json_write Edit "$T/.claude/settings.json")"
  expect 2 "Write the guard hook itself" "$(json_write Write "$T/.claude/hooks/pex-guard.sh")"
  expect 2 "Edit scripts/pex/pex.sh" "$(json_write Edit "$T/scripts/pex/pex.sh")"
  expect 2 "symlink notes.md resolves physically to MANIFEST.md" "$(json_write Edit "$T/notes.md")"
  expect 0 "lead Write a draft" "$(json_write Write "$I/drafts/02-requirements.md")"
  expect 0 "Write outside .discovery" "$(json_write Write "$T/src/app.py")"
  expect 2 "researcher Write requirements" "$(json_write Write "$I/drafts/02-requirements.md" pex-researcher)"
  expect 0 "researcher Write evidence" "$(json_write Write "$I/evidence/SRC-001.md" pex-researcher)"
  expect 2 "challenger Write design review" "$(json_write Write "$I/reviews/design-001.md" pex-independent-challenger)"
  expect 0 "architecture reviewer Write design review" "$(json_write Write "$I/reviews/design-001.md" pex-architecture-reviewer)"
  expect 2 "slicer Write system design" "$(json_write Edit "$I/drafts/04-system-design.md" pex-delivery-slicer)"
  expect 0 "designer Write ADR" "$(json_write Write "$I/drafts/adr/ADR-001.md" pex-system-designer)"
  expect 0 "non-pex subagent follows global rules only" "$(json_write Write "$I/drafts/02-requirements.md" general-purpose)"
  expect 2 "analyst runs pex.sh approve" "$(json_bash "scripts/pex/pex.sh approve I-001 requirements v001" pex-business-analyst)"
  expect 2 "analyst runs pex.sh with a quoted subcommand" "$(json_bash "scripts/pex/pex.sh 'approve' I-001" pex-business-analyst)"
  expect 0 "analyst runs pex.sh status" "$(json_bash "scripts/pex/pex.sh status I-001" pex-business-analyst)"
  expect 2 "lead shell-redirects into MANIFEST.md" "$(json_bash "echo x >> .discovery/I-001/MANIFEST.md")"
  expect 2 "lead sed -i a baseline" "$(json_bash "sed -i '' s/a/b/ .discovery/I-001/baselines/requirements/v001/MANIFEST.md")"
  expect 2 "pex.sh chained with a write" "$(json_bash "scripts/pex/pex.sh status I-001; rm .discovery/I-001/MANIFEST.md")"
  expect 0 "lead runs pex.sh freeze" "$(json_bash "scripts/pex/pex.sh freeze I-001 requirements")"
  expect 0 "lead reads the manifest" "$(json_bash "cat .discovery/I-001/MANIFEST.md")"
  expect 0 "lead reads the manifest via git log" "$(json_bash "git log -- .discovery/I-001/MANIFEST.md")"
  expect 0 "lead stages an initiative with git add" "$(json_bash "git add .discovery/I-001")"
  expect 2 "python3 -c writes the manifest" "$(json_bash "python3 -c 'open(\\\".discovery/I-001/MANIFEST.md\\\", \\\"w\\\").write(\\\"x\\\")'")"
  expect 2 "rm -rf a whole initiative" "$(json_bash "rm -rf .discovery/I-001")"
  expect 2 "cp -r the whole .discovery tree out" "$(json_bash "cp -r .discovery /tmp/x")"
  expect 2 "PEX_ROOT override before pex.sh" "$(json_bash "PEX_ROOT=/tmp/x scripts/pex/pex.sh approve I-001 requirements v001")"
}

MODE=sed; export PEX_GUARD_NO_JQ=1; hook_cases; unset PEX_GUARD_NO_JQ
if command -v jq >/dev/null 2>&1; then MODE=jq; hook_cases; fi
ok "guard hook denies state writes, closed passes and out-of-role writes; allows charter paths (sed$(command -v jq >/dev/null 2>&1 && printf ' and jq') parsing)"

printf '\nsmoke: all checks passed (%s)\n' "$PASSED"
