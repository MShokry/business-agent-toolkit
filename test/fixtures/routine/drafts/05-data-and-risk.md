# Data and risk

## Data concepts and ownership
Link (URL, title, saved-at, read flag). Sam owns all data; the local file is the source of truth.

## Classification, purpose and access
Personal, non-sensitive reading preferences; only Sam's user account can read the file.

## Retention, residency and deletion
Kept until Sam deletes a link; data stays on the laptop.

## Lineage and quality
Entered by Sam; URLs are validated on save.

## Backup, restore and recovery
The export command writes a CSV; restore imports it. Recovery point is the last export.

## Migration and reconciliation
Not applicable: no existing data to migrate.

## Database selection
Access pattern: insert and ordered unread query. Alternatives: SQLite (chosen), JSON file. Exit cost: CSV export. Governed by DEC-001.

## Threat analysis
Local only; the main threat is accidental deletion, reduced by export.

## Abuse cases
Not applicable: a single user on their own machine.

## Privacy
No personal data about other people is stored.

## Compliance
Not applicable: the project lists no compliance frameworks and this is personal data only.

## Failure modes
Corrupted file: detected on open, recovered from export.

## RISK-101 - No automatic backup
Owning-gate: 4
Links: FR-001
Verification: VER-005
Statement: Without automatic backups, links saved since the last export can be lost.
Likelihood: low
Impact: medium
Treatment: accept; manual export only
Acceptance-owner: risk-owner
Residual: yes
