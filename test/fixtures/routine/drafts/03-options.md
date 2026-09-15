# Options analysis

## Decision drivers
NFR-001 (fast saves) and CON-001 (local only) decide storage; FR-002 needs ordered queries.

## Paths considered
| Path | Considered? | Summary | Decision record |
| --- | --- | --- | --- |
| Do nothing | yes | keep losing about three articles a week | DEC-001 defer option |
| Process change | yes | one bookmarks folder; rejected by Sam as already tried | n/a |
| Reuse existing | no | no existing tool of Sam's | n/a |
| Buy | no | hosted services violate CON-001 | n/a |
| Configure | no | nothing to configure | n/a |
| Build | yes | small local command-line tool | DEC-001 |

## Spikes
Not applicable: both storage options are well understood.

## Decision records
DEC-001 selects local storage for the tool.
