---
name: requirements-baseline
description: Write a traceable, testable requirements baseline with stable OUTCOME/BR/FR/NFR/CON/RISK/VER ids, the node field syntax, measurable NFR scenarios, acceptance oracles, and planned verification. Use for Gate 2 drafting and rework.
---

# Requirements baseline

## Node syntax (machine-checked)

Every graph node is a level-two heading, with fields on the lines directly
beneath it and no blank line in between:

```markdown
## FR-003 - Mark a link read
Owning-gate: 2
Links: BR-001
Verification: VER-004
Statement: ...
```

- `Links` and `Verification` are comma-separated exact ids. `none` is allowed
  only where no edge is required.
- A mention in prose, a code block, or a citation is never an edge.
- Ids are `PREFIX-NNN` with three or more digits and are never reused.

## What each node needs

| Node | Links to | Also needs |
| --- | --- | --- |
| GOAL | nothing | Statement, Source |
| OUTCOME | its GOAL | Metric, Baseline, Target, Guardrail |
| BR | at least one OUTCOME | Statement, Source, Rationale, Owner, Priority, Consequence-of-omission, Example, Acceptance-oracle, Assumptions, Dependencies, Open-questions |
| FR | at least one BR | the same fields as BR, plus a planned Verification |
| NFR | an OUTCOME, BR, or FR | Quality, Scenario, a numeric Measure, Verification-method, Verification |
| CON | an OUTCOME, BR, or FR | Statement, Source, Owner, Rationale, Verification |
| RISK | an OUTCOME, BR, or FR | Likelihood, Impact, Treatment, Acceptance-owner, Residual, Verification |
| VER | referenced by a Verification field | Method, Environment, Evidence-owner |

A BR is verified through its FRs or its own `VER`. A requirement that
genuinely will not be verified needs `Deferred: DEC-NNN - reason`, citing a
decided human decision.

## Writing good requirements

- **Business rule vs function.** A BR says what must be true for the business
  ("a refund never exceeds the original charge"). An FR says what the system
  does ("the refund form rejects amounts above the charge with a message").
- **Solutions are not requirements.** "Use Postgres" belongs to Gate 3 unless it
  is a real constraint with a source, in which case it is a CON.
- **Acceptance oracle.** Someone who has not read the code can check it and get
  an unambiguous yes or no.
  - Weak: "search works well".
  - Strong: "searching 'invoice 2024' on the fixture set returns INV-17 and
    INV-18 first".
- **Example.** Use given/when/then with concrete values.
- **Consequence of omission.** What happens if it is left out; this is what
  makes priority debatable on facts.
- **Priority.** `must`, `should`, `could`, or `wont`, owned by the named
  capacity, never by the analyst.

## NFRs are scenarios, not adjectives

Write each as source, stimulus, environment, artifact, response, and **measure
with a number**:

- Weak: "the API is fast and scalable".
- Strong: "50 concurrent authenticated users (source) request the order list
  (stimulus) in production at peak (environment) on the orders API (artifact),
  which responds (response) with p95 under 300 ms and no errors (measure)".

## Exceptions and fallbacks

For every happy path, ask what happens when input is wrong, a dependency is
down, a person is unavailable, or data is missing. Record exceptions and the
manual fallback people use today.

## Before reporting ready

- no `{{placeholder}}` left; `Not applicable: <reason>` where honest
- every open unknown is a proposed question, not a default
- `scripts/pex/verify-requirements.sh <drafts> --with <decisions>` passes
- `scripts/pex/pex.sh trace I-NNN --stage requirements` passes
