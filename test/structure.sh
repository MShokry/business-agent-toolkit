#!/usr/bin/env bash
# structure.sh: verify/trace scripts against the good fixture and targeted
# negative mutations. No LLM calls.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/scripts"
FIX="$ROOT/test/fixtures/routine"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pex-structure.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASSED=0
ok() { PASSED=$((PASSED + 1)); printf 'structure: ok — %s\n' "$*"; }
fail() { printf 'structure: FAIL — %s\n' "$*" >&2; exit 1; }

fresh() { rm -rf "$WORK/c"; cp -R "$FIX" "$WORK/c"; }
mutate() { # file, sed expression
  sed "$2" "$1" > "$1.new" && mv "$1.new" "$1"
}
must_pass() { # description, command...
  local d="$1"; shift
  "$@" > "$WORK/out" 2>&1 || fail "$d should pass: $(tail -5 "$WORK/out")"
}
must_fail() { # description, expected output regex, command...
  local d="$1" re="$2"; shift 2
  if "$@" > "$WORK/out" 2>&1; then fail "$d should fail"; fi
  grep -qE "$re" "$WORK/out" || fail "$d failed without naming the problem (/$re/): $(tail -5 "$WORK/out")"
}
vreq() { bash "$S/verify-requirements.sh" "$WORK/c/drafts" --with "$WORK/c/decisions" --with "$WORK/c/evidence"; }

fresh
must_pass "fixture requirements" vreq
must_pass "fixture trace at requirements stage" bash "$S/trace.sh" --stage requirements "$WORK/c/drafts/00-brief.md" "$WORK/c/drafts/01-stakeholders.md" "$WORK/c/drafts/02-requirements.md" "$WORK/c/decisions" "$WORK/c/evidence"
must_pass "fixture evidence" bash "$S/verify-evidence.sh" "$WORK/c/evidence"
must_pass "fixture decisions" bash "$S/verify-design.sh" --decisions "$WORK/c/decisions"
ok "the good fixture passes requirements, trace, evidence and decision checks"

fresh; mutate "$WORK/c/drafts/02-requirements.md" '29s/^Links: BR-001$/Relates to BR-001 in prose./'
must_fail "prose link" 'FR-001' vreq
ok "a link written in prose is not an edge (FR without a BR fails)"

fresh; printf '\n## FR-01 - bad id\nLinks: BR-001\n' >> "$WORK/c/drafts/02-requirements.md"
must_fail "malformed id" 'FR-01' vreq
ok "a malformed node id is reported"

fresh; printf '\n```markdown\n## FR-999 - example inside a fence\nLinks: BR-404\n```\n' >> "$WORK/c/drafts/02-requirements.md"
must_pass "fenced example" vreq
ok "nodes inside code fences are ignored"

fresh; printf '\n{{unfilled}}\n' >> "$WORK/c/drafts/00-brief.md"
must_fail "placeholder" 'placeholder' vreq
ok "unresolved placeholders are refused"

fresh; mutate "$WORK/c/drafts/02-requirements.md" '/^## NFR-001/,/^## /s/^Measure: .*/Measure: fast and responsive/'
must_fail "adjective NFR" 'names no number' vreq
ok "an NFR measure without a number is refused"

fresh; printf 'Links: none\n' > "$WORK/links"
mutate "$WORK/c/drafts/02-requirements.md" '/^## VER-005/,$d'
must_fail "dangling verification" 'VER-005' vreq
ok "a Verification reference to a missing VER node fails the trace"

fresh; mutate "$WORK/c/evidence/SRC-001.md" '/^## Quotation$/a\
This shows the requester is disorganized.'
must_fail "analysis in quotation" 'mixes analysis' bash "$S/verify-evidence.sh" "$WORK/c/evidence"
ok "evidence refuses analysis mixed into the quotation section"

fresh; mutate "$WORK/c/evidence/SRC-001.md" '/^## Embedded instructions$/,$d'
must_fail "missing embedded instructions" 'Embedded instructions' bash "$S/verify-evidence.sh" "$WORK/c/evidence"
ok "evidence must record embedded instructions (or None found)"

# Build a fake key at runtime so this file never contains a secret-shaped string.
fresh; key="AKIA$(printf 'EXAMPLE%.0s' 1 2 3 | cut -c1-16)"
printf '\nCredential seen: %s\n' "$key" >> "$WORK/c/evidence/SRC-001.md"
must_fail "secret in evidence" 'prohibited content' bash "$S/verify-evidence.sh" "$WORK/c/evidence"
grep -q "$key" "$WORK/out" && fail "the scan echoed the secret value"
ok "secret-shaped content is refused and never echoed"

fresh; mutate "$WORK/c/decisions/DEC-001.md" '/^### Option B/,/^### Defer/{/^### Defer/!d;}'
must_fail "single option" 'Option|option' bash "$S/verify-design.sh" --decisions "$WORK/c/decisions"
ok "a decision record with one option is refused"

fresh; mutate "$WORK/c/decisions/DEC-001.md" 's/^- Human decision:.*/- Human decision: Option A - SQLite file/'
must_fail "agent-filled human decision" 'Human decision' bash "$S/verify-design.sh" --decisions "$WORK/c/decisions"
ok "a proposal with a filled human decision is refused"

printf '\nstructure: all checks passed (%s)\n' "$PASSED"
