# Build-session decisions

`BUILD-SPEC.md` required these answers before the build. Each one is
recorded as the build session's decision, and every product-facing value is a
per-project default in `.discovery/pex.config`, not a fixed rule. The toolkit
is meant to be embedded in other projects.

| # | Question | Answer | Where it lives |
| --- | --- | --- | --- |
| 1 | Lead adapter for the first release | Claude Code. Codex and OpenCode are refused before any write. | `bin/init.sh`, `templates/adapters/claude/` |
| 2 | Sensitive workflows | Fail-closed: discovery through readiness review are supported, and handoff authorization is refused. | `sensitive_workflows=fail-closed`; `pex.sh approve` |
| 3 | Where approvals live | In repository files: `MANIFEST.md` tables written only by `pex.sh`. | `receipt_sources=user-turn` (extendable to human-controlled systems) |
| 4 | Upstream material | Original equivalents; nothing copied. | `NOTICE.md` |
| 5 | Data handling defaults | Configurable with a strict default. Allowed providers default to the lead adapter's provider; secrets, credentials, personal data, payment data, and confidential-marked content are prohibited; each initiative confirms or narrows the policy at Gate 1. | `allowed_providers`, `prohibited_content`, `redaction_rule`, `compliance_frameworks=none` |
| 6 | Diagram format | Mermaid, configurable. | `diagram_format=mermaid` |
| 7 | How execution consumes a handoff | By Git reference (commit, bundle path, aggregate hash). | `handoff_consumption=git-reference`; `pex.sh export` |
| 8 | WIP and supersession authority | One active (Now) slice. Only the sponsor, or the requirement owner for their own baseline, may supersede or cancel. | `wip_active_slices=1`, `supersession_authority=sponsor` |
| 9 | Implementation shape | A, script-enforced: `pex.sh` is the only writer of state and checks preconditions; a Claude PreToolUse hook denies direct edits. | `scripts/pex.sh`, `.claude/hooks/pex-guard.sh` |
| 10 | Compliance frameworks | None by default, configurable per project and narrowed per initiative. | `compliance_frameworks=none` |

## Shapes considered

- **A. Script-enforced (chosen).** One bash script owns every state change and
  refuses anything whose preconditions fail. A hook backs it up by denying
  direct edits in Claude Code. The strength is that the rules hold for any AI
  tool that runs the script, with deterministic tests and no model calls. The
  cost is that the script is large and the hook's reach depends on the runtime.
- **B. Prompt-enforced.** Rules live only in instructions, with checks run
  on request. It is smaller, but nothing stops an agent from editing a
  manifest or approving on its own. It was rejected because the proposal's
  central invariants (human approval, immutable baselines) would be
  instructions only.
