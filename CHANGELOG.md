# Changelog

## v0.1.0 - 2026-09-14

First release: the Claude Code adapter, with routine and standard initiatives
supported end to end, and sensitive initiatives supported through design and
readiness review but fail-closed at handoff authorization.

### Added

- `bin/init.sh`: a scaffolder that never overwrites. It writes the project
  policy (`.discovery/pex.config`), the tool-neutral lead flow, six role
  charters, six skills, initiative templates, `scripts/pex/`, and the Claude
  adapter. Codex and OpenCode are refused before any write.
- `scripts/pex.sh`: the only writer of initiative `MANIFEST.md`, frozen
  baselines, and decision records.
  - It enforces the canonical status machine, human receipts, one owner per
    status, hash-bound approvals, immutable proposals, residual-risk
    acceptance, invalidation from a gate, execution rejection routes, drift
    checks, and Git-reference export.
  - It also provides the agent-toolkit field map.
- `scripts/trace.sh` and `nodes.awk`/`trace.awk`: the Link Syntax Contract
  parser and the stage-aware Trace Graph cardinality checks.
- `scripts/verify-requirements.sh`, `verify-design.sh`, `verify-handoff.sh`,
  and `verify-evidence.sh`: structural checks per gate, plus a heuristic scan
  for prohibited content.
- Claude adapter:
  - `pex-*` subagents, the `/discover` command, and skill wrappers;
  - a `pex-guard.sh` PreToolUse hook that denies direct manifest, baseline,
    and proposed-decision edits, and scopes subagent writes by role when the
    runtime identifies the agent.
- Tests with no LLM calls: `test/smoke.sh`, `test/structure.sh`,
  `test/lifecycle.sh`, and `test/invariants.sh`.

### Hardened after independent review (before release)

Two read-only reviews (Codex with GPT, and OpenCode with GLM) were run
against the first build.

- **Guard hook:**
  - It now protects `pex.config`, its own settings and hook, `scripts/pex/`,
    and the transaction files.
  - It resolves symlinks.
  - It denies Bash commands that mention protected paths unless they are a
    single `pex.sh` call or a read-only command.
  - It denies bulk operations on `.discovery`, `PEX_ROOT` overrides, and
    quoted pex.sh subcommands from subagents.
  - It lets only the matching reviewer subagent write review files.
- **`pex.sh` authority checks:**
  - Declines require the deciding capacity.
  - Named-person question and assumption owners must match exactly.
  - Risk acceptance must use the risk's named capacity and is bound to a
    digest of the risk's wording.
  - READY WITH ACCEPTED RISKS reads acceptance owners from the RISK nodes.
- **`pex.sh` state changes:**
  - Invalidation derives the owning gate from impact ids, and ids must exist
    (VER ids are allowed).
  - `reject` must cite the exported commit or hash.
  - `map` needs an authorized packet.
  - `export` needs the committed initiative, with no open blocking questions.
  - Profile and policy changes after Gate 1 need a Gate 1 reopen.
  - Admissibility config edits need policy re-confirmation.
- **`pex.sh` robustness:**
  - State-changing commands take a lock and commit `MANIFEST.md` atomically.
  - Interrupted freezes and decisions can be retried.
- **Added:**
  - the delivery representative's feasibility approval at Gate 5
    (`delivery_feasibility`);
  - coverage counts written to `MANIFEST.md` at approval;
  - `question reopen`;
  - a fixed set of review closure values;
  - `prohibited_patterns`.

### Known limits

- Live permission boundaries and the fresh-context review behaviour are
  UNVERIFIED until the checks in `docs/ACCEPTANCE-RUN.md` are run.
- The sensitive profile cannot be authorized for handoff in this release.
- Update or merge of an already-scaffolded project is out of scope.
  Re-running `init.sh` only adds missing files.
