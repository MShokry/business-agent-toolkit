---
name: execution-handoff
description: Slice an approved design into vertical Now/Next/Later slices and write the execution packet for the Now slice only, as a contract that maps deterministically into agent-toolkit's .agents/T-<id>.md without prescribing files or estimates. Use for Gates 5 and 6 and for drift or rejection assessment.
---

# Execution handoff

## Vertical slices

A slice is vertical when an actor can do something new end to end after it
ships, or when it tests a critical assumption end to end. Useful ways to cut:

- by workflow step (capture first, review later)
- by business rule variation (domestic orders before international)
- by data variation (one file format before all of them)
- happy path first, then the single most damaging failure path
- a spike slice around the riskiest assumption, with a clear yes/no outcome

Anti-patterns: "database layer", "API layer", "UI layer", and "set up
monitoring" as separate slices. Each slice carries its own data, security,
observability, migration, rollout, and verification work.

## Now / Next / Later

- **Now:** the slice being handed to execution, up to the project WIP limit.
- **Next:** ordered slices at outcome level.
- **Later:** outcomes and hypotheses only.

Task-level detail exists only for the Now slice. Elaborating later slices is
speculative work that will be redone.

For each slice, link its outcome and requirements. Link each applicable NFR,
CON, RISK, and ADR, or record `Not-applicable: ID - reason`. A node applies
when it shares a linked requirement or outcome with the slice. Name the
dependencies, and how each could be decoupled.

## The packet is a contract

It fixes outcomes, constraints, interfaces, and accepted decisions. It does
not prescribe source files, classes, algorithms, or estimates; the execution
planner owns file scope, implementation, and estimates, unless an approved ADR
makes something contractual.

Required, per `templates/initiative/07-execution-handoff.md`:

- baseline references copied from `MANIFEST.md`, the slice, execution
  repository, target branch, immutable base SHA, clean-tree policy, prohibited
  paths, target agent-toolkit version and commit, and build/test/platform/
  dependency/credential constraints
- `Blocking questions: none` (anything else stops the packet)
- per task: problem, actor, outcome, value, risk class with rationale, smallest
  viable slice and why it is not smaller, blast radius, in-scope and
  out-of-scope, fixed decisions vs delegated choices, constraints with ids,
  permissions/dependencies (`none` explicitly), migration, rollout, rollback,
  observability, documentation, non-blocking open questions
- 1 to 7 acceptance criteria per task, each with an exact input and observable
  output, verification id, environment, fixtures, tolerance, method, and
  evidence owner. Split larger slices into several tasks.

## Mapping to agent-toolkit

`pex.sh map I-NNN TASK-NNN` prints the deterministic mapping:

| Packet field | `.agents/T-<id>.md` section |
| --- | --- |
| Actor, problem, outcome, value | Goal |
| Acceptance criteria | Acceptance criteria and empty ledger rows |
| Constraints, fixed decisions, obligations | Constraints (with source ids) |
| Permissions-and-dependencies | New permissions required (`none` when empty) |
| Baselines and ADRs | Decisions log |
| Risk class and rationale | Task class proposal |
| Smallest viable slice, why not smaller | Simplest version considered |
| Blast radius | Blast radius |
| Non-blocking open questions | Open questions |
| (not supplied) | Files in scope: owned by the execution planner |

If a field is missing, the map refuses and names the owning gate. The
execution planner rejects rather than guessing.

## Change control, rejection, drift

- Material changes discovered during execution return to the owning gate
  (`pex.sh reject`, then `invalidate`). Execution never absorbs them silently.
- **Drift:** list changed paths between the base and the current HEAD. If none
  touches an approved outcome, constraint, or interface, the refresh is
  packet-only: new SHA, new frozen handoff candidate, readiness review, and
  re-authorization. Otherwise report the impacted ids for invalidation. Never
  substitute a SHA silently.
