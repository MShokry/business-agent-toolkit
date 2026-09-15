# Adapters and permission boundaries

The canonical team (lead flow, charters, skills, templates, `pex.sh`) is
tool-neutral. An adapter binds it to one runtime. This page says what each
boundary really rests on, so nobody mistakes a configuration file for
enforcement.

## Layers of protection

| Layer | What it guarantees | What it does not |
| --- | --- | --- |
| `pex.sh` preconditions | For anyone who **uses** the script: no approval without a human receipt, the exact hash, and every required capacity; no freeze from the wrong status; no decision by a non-owner; no edit to an approved baseline without a recorded invalidation; no handoff authorization for sensitive work. Covered by `test/lifecycle.sh`. | It cannot stop someone from bypassing the script and editing files directly, and it cannot tell whether a receipt reference is truthful. |
| `verify_bundle` hashes | Any edit to a frozen bundle is detected at the next state change and refused. Frozen bundles are also read-only on disk. | Detection, not prevention. Git history is the durable record. |
| Claude `pex-guard.sh` hook | In every session, denies Edit/Write/MultiEdit/NotebookEdit on `MANIFEST.md`, `baselines/`, proposed decision records, closed review passes, `pex.config`, the pex.sh lock and working copy, `.claude/settings*.json`, `.claude/hooks/`, and `scripts/pex/`, after resolving symlinks. It denies Bash commands that mention a protected path unless they are a single `pex.sh` call or a read-only command, bulk `rm`/`cp`/`mv`/`rsync`/`tar`-style operations on `.discovery`, and `PEX_ROOT` overrides. Covered by `test/smoke.sh` with synthetic hook input, in both jq and sed parsing modes. | Tool calls that do not pass through PreToolUse. Writer programs it does not recognize, when they reach a protected file without naming it (for example a path assembled at runtime). Hardlinks, bind mounts, and races between the check and the write. People and tools outside Claude Code. It is pattern matching, not a sandbox. |
| Per-role write scope | When the hook input carries `agent_type` for a `pex-*` subagent, writes outside that role's charter paths and state-changing `pex.sh` commands (quoted or not) are denied. Review files are writable only by the matching reviewer subagent while `review_write_requires_agent_type=yes`. | **UNVERIFIED:** this relies on Claude Code including `agent_type` for subagent tool calls. If the field is absent, role scoping falls back to the global rules and review writes are denied to everyone, which fails closed. Set the key to `no` only after recording that result in the acceptance run. |
| Subagent `tools:` lists | The challenger and architecture reviewer have no Bash; the researcher has no Edit or Bash. | **UNVERIFIED** until observed in the live run. A tool list is configuration, not proof. |
| Fresh-context reviews | Each review is a new subagent dispatch whose prompt contains only the frozen candidate and allowed inputs. | **UNVERIFIED.** It depends on the lead following the flow, and on the runtime not sharing context between subagents. A different model or vendor is stronger, but not automated here. |
| Human receipts | `pex.sh` refuses agent, artifact, research, tool, model, and assistant sources, and anything not in `receipt_sources`. | It cannot prove a `user-turn` reference came from a human. The lead instructions forbid inventing one, and the transcript is the audit trail. |

## What stays trust-based

Independent reviews of this release (one with Codex and GPT, one with OpenCode
and GLM) raised these limits. Some are mitigated, but none can be closed by
scripts in the repository itself:

- **Receipt authenticity.** `pex.sh` checks a receipt's shape, its source,
  and that the named human holds the capacity. It cannot prove that
  `user-turn:<ref>` came from a person. The session transcript is the audit
  trail. For stronger assurance, add a human-controlled `receipt_sources`
  entry, such as signed commits or a ticket system.
- **Review independence.** A review file declares its role, `Fresh-context:
  yes`, and the candidate hash; `pex.sh` checks those fields and the
  closure-by-number rule. That the reviewer really ran in a fresh context
  rests on the lead following the flow. The hook narrows who may write the
  file, but that is UNVERIFIED.
- **Shell access.** An agent with a general shell can defeat any pattern-based
  hook. In adversarial settings, protect `.discovery/**` and `scripts/pex/**`
  with OS permissions, protected branches, or required human review of commits,
  or run `pex.sh` as a separate writer the agent cannot modify.
- **Concurrency and interruption.** State-changing `pex.sh` commands hold
  `.discovery/.pex.lock` and replace `MANIFEST.md` in a single rename. Two
  side effects can still happen before that rename: a bundle directory, and a
  decision record append. An unrecorded bundle directory is ignored and
  numbered past. Re-running an interrupted `decide` or `decision-supersede`
  with the same values completes it. A stale lock left by a killed process is
  removed by hand.
- **Prohibited content.** Category names in `prohibited_content` are policy.
  Only the built-in secret shapes and the project's `prohibited_patterns` are
  machine-checked.

## Claude Code (implemented)

Files written into the target:

- `.claude/agents/pex-*.md`: thin subagents with restricted tools and
  `model: <--claude-model>` (default `inherit`). Each body points to its
  canonical charter.
- `.claude/commands/discover.md`: the lead entry point. It reads
  `.discovery/_toolkit/discovery-flow.md`.
- `.claude/skills/pex-*/SKILL.md`: wrappers that point to the canonical skills.
- `.claude/hooks/pex-guard.sh` and `.claude/settings.json`: hook registration.

If `.claude/settings.json` already existed, `init.sh` does not touch it and
prints a warning. Merge the `hooks` block from
`.discovery/_toolkit/adapters/claude/settings.hooks.json` by hand, and verify
it with the live check in `docs/ACCEPTANCE-RUN.md`.

The hook uses `jq` when present and a `sed` fallback otherwise. When a write
mentions `.discovery/` but its target path cannot be read, the hook fails
closed.

## Codex, OpenCode (not implemented)

`init.sh --adapter codex|opencode` is refused before anything is written. A
future adapter must:

- bind the same lead flow;
- give each role a separate context with the charter's write scope;
- deny direct writes to state files where the runtime allows it;
- document here, row by row, which boundaries are enforced and which are
  instructions only, and add live checks to `docs/ACCEPTANCE-RUN.md`.
