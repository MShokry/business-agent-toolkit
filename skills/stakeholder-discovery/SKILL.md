---
name: stakeholder-discovery
description: Plain-language discovery of the problem, affected stakeholders, decision authority, measurable outcomes, and open questions, without inventing answers. Use for Gate 1 framing, whenever a requester lacks business vocabulary, and when deciding which questions to ask next.
---

# Stakeholder discovery

The goal is shared understanding that a human has confirmed, not a document
that looks complete. Every sentence you write down should trace to something a
human said, a cited source, or an explicitly recorded `unknown`.

## 1. Problem before solution

Ask in this order, stopping to reflect each answer back:

1. What is happening today that should not be, or not happening that should?
2. Who experiences it, and how often?
3. How do you know? (an observation, a number, a complaint, a guess)
4. What would be measurably different if this were solved?
5. What must not get worse while solving it?
6. What is explicitly *not* part of this?

If the requester opens with a solution ("we need a dashboard"), record it as a
candidate option for Gate 3 and ask which problem it would solve.

## 2. Stakeholder sweep

For each category, ask whether anyone is affected. Record roles, never invented
opinions:

- people who use the result, and people whose work changes because of it
- people who pay for it or own its budget
- people who operate, support, or are on call for it
- people the data is about (data subjects)
- compliance, legal, finance, security, sales, or operations, when affected
- people who can stop it (approvers, regulators, contract counterparties)

For each stakeholder: interest, how they are affected, how they will be
consulted, and who represents them. "Unassigned" is a valid, visible answer.

## 3. Decision rights

Explain the capacities in plain words:

| Capacity | Decides |
| --- | --- |
| sponsor | whether this is worth doing, priority, go/no-go, profile |
| product-owner | what is in scope, requirement and slice approval, handoff authorization |
| architect | system boundaries and significant technology choices |
| data-owner | what data may be used for, retention, access |
| risk-owner | whether a remaining risk is acceptable |
| delivery-rep | whether slices are feasible to execute |

Ask who holds each one. Never infer it from a job title or repository access.
A solo requester may hold several after you explain, per capacity, what they
will be accountable for. For organizational or sensitive decisions, a missing
owner is a blocking question addressed to the role that can appoint them.

## 4. Outcomes

Each outcome has a metric, a baseline (or `unknown` with a question id), a
target with a date, and a guardrail.

- Weak: "users are happier".
- Strong: "support tickets about lost articles fall from about 12 a week
  (baseline, SRC-003) to under 2 a week within 60 days, without increasing
  save time beyond 10 seconds".

## 5. Questions

Classify every question before asking it:

- **blocking**: an answer is needed before the named gate can pass;
- **non-blocking**: work can proceed, and the answer refines it.

Write each as: gate, question, why it matters, example answers, answer owner
(capacity or named person), resolution owner (the lead), and due trigger.

Ask at most five related blocking questions in one batch, ranked by how much
downstream work each answer unblocks. The rest stay queued and visible. Never
downgrade a blocking question to shorten the list.

For requesters without business vocabulary, offer examples, not leading
answers: "Some teams measure this as time saved per week, others as errors
avoided. Which is closer to what you care about, or is it something else?"

## 6. Reflect and record

After each answer, restate it in one sentence ("So: only you will use this, and
losing a saved link is the thing to prevent. Right?"). Record it only after
confirmation. Never ask again something already answered unless new evidence
contradicts it, and cite the recorded answer when you reopen it.

## 7. Sensitive triggers checklist

Ask directly, and record the answers as evidence for the sponsor's profile
decision:

- identity or authentication, payments
- regulated, employee, or customer data
- contractual or compliance exposure
- safety impact
- irreversible production migration
- high scale or blast radius
- material security or privacy risk

Any "yes" sets a `sensitive` floor that no agent or convenience approval can
lower. Narrowing scope to remove the trigger is the sponsor's decision.
