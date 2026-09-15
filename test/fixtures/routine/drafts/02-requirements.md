# Requirements

## Current process
Sam saves links as browser bookmarks or chat messages to self and later searches by memory.

## Target process
Sam pastes a link into one local tool that lists unread links and marks them read.

## Exceptions and manual fallbacks
If the tool is unavailable, Sam keeps the link in a text file and adds it later.

## BR-001 - One place for articles to read
Owning-gate: 2
Links: OUTCOME-001
Statement: Every article Sam intends to read is kept in one list.
Source: SRC-001
Rationale: Scattered links cause the lost articles.
Owner: product-owner
Priority: must
Consequence-of-omission: Articles keep getting lost.
Example: Sam saves a newsletter link on Monday and finds it in the list on Friday.
Acceptance-oracle: Every link Sam saved is present in the list.
Assumptions: none
Dependencies: none
Open-questions: none

## FR-001 - Save a link
Owning-gate: 2
Links: BR-001
Verification: VER-001
Statement: Sam can save a URL with an optional title.
Source: SRC-001
Rationale: Saving must be quicker than bookmarking.
Owner: product-owner
Priority: must
Consequence-of-omission: No list exists.
Example: Given an empty list, when Sam saves https://example.test/a, then the list shows it as unread.
Acceptance-oracle: The saved URL appears in the unread list.
Assumptions: none
Dependencies: none
Open-questions: none

## FR-002 - List unread links
Owning-gate: 2
Links: BR-001
Verification: VER-002
Statement: Sam can list unread links newest first and mark one read.
Source: SRC-001
Rationale: Finding is the outcome that matters.
Owner: product-owner
Priority: must
Consequence-of-omission: Saved links are still not findable.
Example: Given two saved links, when Sam lists unread, then both appear newest first.
Acceptance-oracle: The list shows exactly the unread links in newest-first order.
Assumptions: none
Dependencies: FR-001
Open-questions: none

## NFR-001 - Saving is fast
Owning-gate: 2
Links: FR-001
Verification: VER-003
Quality: performance
Source: SRC-001
Owner: product-owner
Priority: should
Scenario: Sam saves a link on a laptop with 1000 links already stored.
Measure: a save completes in under 2 seconds at p95 over 20 saves
Verification-method: timed script

## CON-001 - Local storage only
Owning-gate: 2
Links: BR-001
Verification: VER-004
Statement: Links are stored only on Sam's machine.
Source: SRC-001
Owner: sponsor
Rationale: Sam does not want an account or a hosted service.

## RISK-001 - Losing the list file
Owning-gate: 2
Links: FR-001
Verification: VER-005
Statement: A corrupted or deleted file loses every saved link.
Likelihood: low
Impact: high
Treatment: reduce with an export command
Acceptance-owner: risk-owner
Residual: no

## VER-001 - Save test
Owning-gate: 2
Method: automated test
Environment: local
Evidence-owner: execution tester

## VER-002 - List ordering test
Owning-gate: 2
Method: automated test
Environment: local
Evidence-owner: execution tester

## VER-003 - Save timing script
Owning-gate: 2
Method: timed script over 20 saves with 1000 stored links
Environment: developer laptop
Evidence-owner: execution tester

## VER-004 - Network inspection
Owning-gate: 2
Method: inspection that no network call is made
Environment: local
Evidence-owner: execution reviewer

## VER-005 - Export round trip
Owning-gate: 2
Method: automated export then import comparison
Environment: local
Evidence-owner: execution tester
