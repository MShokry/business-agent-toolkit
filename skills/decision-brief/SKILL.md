---
name: decision-brief
description: Write decision records that give a human owner at least two viable options plus defer/status quo, with evidence, pros, cons, risks, cost/time, reversibility, downstream consequences, and a labeled recommendation, leaving the human decision empty. Use for every material business or architecture choice and before any approval request.
---

# Decision brief

A decision brief makes a choice easy for the right human to make well. It is
not a way to make the choice for them.

## When a choice is material

Write a DEC record when the choice is expensive to reverse, externally visible,
costly, risky, constrains later gates, or is simply something a stakeholder
would expect to be asked about. When in doubt, ask the lead; the answer is
cheaper than an unasked decision.

## Structure

Use `templates/initiative/DEC.md`:

- **Owner**: exactly one accountable capacity. Consultation can be broad;
  accountability is singular.
- **Links**: the drivers (`BR/NFR/CON/RISK` ids) that make the options differ.
- **Evidence**: `SRC-` ids with confidence.
- **Why now**: what the decision blocks.
- **At least two viable options.** Viable means a reasonable owner could pick
  it with the evidence given. An option written to lose is a strawman; replace
  it with a real alternative or say only one path is viable and why.
- For every option: pros, cons, risks, cost/time, reversibility (including exit
  or migration cost), and downstream consequences for later gates.
- **Defer/status quo**: the consequence of not deciding now, or "not meaningful
  because ...".
- **Recommendation**: one option, the reason, and a confidence level.

## The fields you never fill

`Human decision`, `Reason`, `Candidate hash`, `Receipt source/reference`, and
`Consequences acknowledged` stay empty in the proposal, permanently.
`pex.sh decide` appends a `### Record` with the owner's own words after they
answer. Structural checks reject a proposal with any of these filled.

## Presenting it

When the lead presents a brief:

1. Show the options side by side in the owner's vocabulary.
2. Label the recommendation as the agent's, with its confidence.
3. For each capacity the owner holds, state what becomes fixed, what residual
   risk remains, what stays reversible, and what later change would be
   invalidated.
4. Ask for a decision on the exact proposal hash. Accept "none of these" as an
   answer, and route it to `options-rework`.

## Changing a decision

Proposed records are append-only. A correction is a new DEC with
`Supersedes: DEC-NNN`. Once it is proposed, the original owner runs
`pex.sh decision-supersede`. The original wording is preserved forever.

## Delegation

An owner may delegate a reversible choice ("the implementer picks the argument
parsing library"). Record the delegation itself as the decided option, so the
delegated choice has an owner and a reason without inventing a human receipt
for the delegated detail.
