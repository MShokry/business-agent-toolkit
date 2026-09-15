# System design

## System context
Sam uses a local command-line tool; there are no external systems.

```mermaid
flowchart LR
  Sam((Sam)) --> CLI[reading-list CLI] --> DB[(local SQLite file)]
```

## Containers and boundaries
One command-line program and one local database file, both owned by Sam.

## Integrations and public contracts
Not applicable: no integrations; the CLI commands are the only interface.

## Deployment
Installed on Sam's laptop.

## Trust boundaries
Single user on their own machine; the file inherits operating system permissions.

## Runtime flows
Save: parse URL, insert row, confirm. List: query unread newest first.

## Failure, retry, idempotency and consistency
Saves are single transactions; saving the same URL twice keeps one row.

## Observability
Errors print to stderr with a non-zero exit code.

## Capacity
Designed for 10000 links; NFR-001 is measured at 1000.

## Rollout
Sam installs the first version directly.

## Rollback
Reinstall the previous version; the export file restores data.

## Operational ownership
Sam runs and supports the tool.

## Stack selection
Drivers NFR-001 and CON-001. Alternatives: a Python CLI with SQLite (chosen), a Node CLI with a JSON file. The chosen option keeps saves fast as the list grows. Exit cost: the export command makes leaving cheap. Governed by DEC-001.

## Delegated to implementation
Language version, argument parsing library, and table layout details; delegated by Sam as architect.
