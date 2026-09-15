# Delivery map

## Now
SLICE-001: save and list links end to end, because it delivers the whole outcome.

## Next
None yet.

## Later
SLICE-002: import existing bookmarks, a hypothesis to validate after first use.

## Dependencies and decoupling
SLICE-002 depends on SLICE-001's storage; an import file format would decouple it.

## SLICE-001 - Save and list links
Owning-gate: 5
Links: OUTCOME-001, BR-001, FR-001, FR-002, NFR-001, CON-001, RISK-001, RISK-101, ADR-001
Horizon: now
Order: 1
Actor-outcome: Sam saves a link and finds it in the unread list.
Includes: storage, export for recovery, timing check, tests
Dependencies: none

## SLICE-002 - Import bookmarks
Owning-gate: 5
Links: OUTCOME-001, BR-001
Horizon: later
Order: 2
Actor-outcome: Sam's existing bookmarks appear in the list.
Includes: import validation and tests
Dependencies: SLICE-001
Not-applicable: CON-001 - import reads a local browser export file and adds no new storage location
