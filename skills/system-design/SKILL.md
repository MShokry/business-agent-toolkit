---
name: system-design
description: Requirement-driven system, data, and risk design, where data is modeled before storage, stack and database are compared against approved drivers with exit cost, failure semantics and operability are explicit, ADRs record significant decisions, and threats, abuse, and privacy are analyzed at design time. Use for Gate 4.
---

# System design

Design answers the approved requirements and the decided direction. It does
not reopen them, and it does not decide what a human owns.

## Order of work

1. **Context.** Actors, external systems, and the boundary. Draw it in the
   project's `diagram_format`.
2. **Boundaries.** Deployable units, their responsibilities, and their owners.
   Contracts between them, with the owner and versioning of each.
3. **Runtime flows.** The important normal flows, then their failure flows.
4. **Failure semantics.** For each flow: timeouts, retries and their limits,
   idempotency keys, ordering, and the consistency model (and what a user sees
   during inconsistency).
5. **Data model.** Concepts, identifiers, relationships, states, source of
   truth, owning capacity.
6. **Data lifecycle.** Classification, purpose, access, retention, residency,
   lineage, quality rules, backup and restore (with RPO/RTO numbers),
   migration, reconciliation, and deletion (and how deletion is proven).
7. **Storage selection.** Only now. Access patterns and consistency needs
   first, then viable alternatives.
8. **Stack selection.** Compare alternatives against the criteria below.
9. **Operability.** Observability tied to NFR measures, capacity with numbers,
   rollout, rollback, operational ownership, and cost owner.
10. **Risk.** Threats, abuse cases, privacy, compliance, and failure modes (see
    below).
11. **ADRs and delegation.** Record significant decisions; list what is
    delegated to implementation.

## Selection criteria (stack and database)

Compare at least two viable alternatives on:

| Criterion | Question |
| --- | --- |
| requirements fit | which drivers does it satisfy, with evidence? |
| access patterns | does it serve the actual reads, writes, and queries? |
| organizational capability | can the people who will run it operate it? |
| operability | backup, upgrade, monitoring, incident handling |
| support horizon | maintained for the expected life of the system? |
| lock-in | what is proprietary, and what does leaving require? |
| cost | build, run, and people cost |
| exit path | migration or exit cost if the choice proves wrong |

Cite the governing DEC. The structural check requires the words
"alternative", an exit or migration cost, and a DEC id in each selection
section. It cannot tell whether the comparison is honest; the reviewer and
the owners judge that.

## When to write an ADR

Write one when a decision is expensive to reverse, externally visible, crosses
a team or trust boundary, constrains future options, or would surprise a new
engineer. Each ADR links its drivers, names its governing DEC, and states
context, decision, consequences, and reversibility. Delegated reversible
details do not need ADRs; list them under "Delegated to implementation".

## Design-time risk analysis

Work from the trust boundaries:

- **Threats.** For each crossing: who could spoof identity, tamper with data,
  deny having acted, read what they should not, exhaust resources, or gain
  privileges? What control applies?
- **Abuse cases.** How could a legitimate feature be misused (bulk export,
  enumeration, free-tier exploitation, social engineering of support)?
- **Privacy.** Which personal data, for what purpose, minimized how, retained
  how long, and how subject requests are honoured.
- **Compliance.** For each framework in the data handling policy: what it
  requires here.
- **Failure modes.** Detection, impact, recovery, and who is paged.

Record each remaining risk as a `RISK-` node. Use `Residual: yes` when it
remains after treatment, and name the acceptance owner. For `sensitive`
initiatives, threats, abuse cases, privacy, trust boundaries, and recovery
sections may never be `Not applicable`.

## Before reporting ready

- `scripts/pex/verify-design.sh --decisions .discovery/I-NNN/decisions` passes
- no human decision field filled, no risk accepted by you
- open unknowns are proposed questions, not defaults
