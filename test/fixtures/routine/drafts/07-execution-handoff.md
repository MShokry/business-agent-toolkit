# Execution handoff packet

## Packet
Initiative: __INITIATIVE__
Requirements-baseline: __REQ_REF__
Design-baseline: __DES_REF__
Delivery-baseline: __DEL_REF__
Slice: SLICE-001
Repository: __REPOSITORY__
Target-branch: main
Base-sha: __BASE_SHA__
Clean-tree-policy: execution starts from a clean tree at Base-sha
Prohibited-paths: none known
Agent-toolkit-version: __TKV__
Agent-toolkit-commit: __TKC__
Build-test-constraints: Python 3.12 standard library only
Handoff-consumption: git-reference

## Blocking questions
none

## Accepted non-blocking uncertainties
none

## Approvals and residual-risk acceptance
Requirements, design and delivery approved by Sam Solo; RISK-101 accepted by Sam Solo as risk-owner.

## Change control
Material requirement or design changes found during execution return to the owning gate through the pre-execution lead.

## TASK-001 - Save links durably
Owning-gate: 6
Links: SLICE-001, FR-001, NFR-001, CON-001, RISK-001, RISK-101
Verification: VER-001, VER-003, VER-005
Problem: Sam has nowhere single to save a link.
Actor: Sam
Outcome: A saved link is stored locally and can be exported.
Business-value: OUTCOME-001 findable articles
Risk-class: routine
Risk-class-rationale: personal local tool with no external contract
Smallest-viable-slice: save plus export, without titles lookup
Why-not-smaller: without export, RISK-001 has no treatment
Blast-radius: only Sam's local reading list file
In-scope: save command, duplicate handling, export command
Out-of-scope: import, sync, title fetching
Fixed-decisions: DEC-001 and ADR-001 fix a local SQLite file
Delegated-choices: argument parsing and table layout
Constraints: CON-001 local only; NFR-001 save under 2 seconds p95
Permissions-and-dependencies: none
Migration: none
Rollout: Sam installs the tool locally
Rollback: reinstall previous version and import the export
Observability: errors on stderr with non-zero exit
Documentation: README usage for save and export
Open-questions: none

### Acceptance criteria
| AC | Criterion | Verification | Environment | Fixtures | Tolerance | Method | Evidence owner |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AC1 | saving https://example.test/a to an empty list shows it once as unread | VER-001 | local | empty database | exact | automated test | execution tester |
| AC2 | 20 saves with 1000 stored links complete under 2 seconds at p95 | VER-003 | developer laptop | 1000 generated links | p95 below 2.0 s | timed script | execution tester |
| AC3 | export then import reproduces every stored link | VER-005 | local | 50 generated links | exact row equality | automated test | execution tester |

## TASK-002 - List and mark read
Owning-gate: 6
Links: SLICE-001, FR-002
Verification: VER-002
Problem: Saved links are not findable without a list.
Actor: Sam
Outcome: Sam lists unread links newest first and marks one read.
Business-value: OUTCOME-001 findable articles
Risk-class: routine
Risk-class-rationale: read-only query plus one flag update
Smallest-viable-slice: list unread and mark read
Why-not-smaller: listing without marking read cannot keep the list current
Blast-radius: only Sam's local reading list file
In-scope: list unread, mark read
Out-of-scope: search, tags
Fixed-decisions: ADR-001 local SQLite file
Delegated-choices: output formatting
Constraints: CON-001 local only
Permissions-and-dependencies: none
Migration: none
Rollout: same install as TASK-001
Rollback: reinstall previous version
Observability: errors on stderr with non-zero exit
Documentation: README usage for list and read
Open-questions: none

### Acceptance criteria
| AC | Criterion | Verification | Environment | Fixtures | Tolerance | Method | Evidence owner |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AC1 | with links saved at t1 and t2, list shows t2 then t1; after marking t2 read only t1 remains | VER-002 | local | two saved links | exact order | automated test | execution tester |
