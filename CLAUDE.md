# Contributing to pre-execution-team

This repository is the **toolkit**, not a project that uses it. `README.md` is
the design proposal and `BUILD-SPEC.md` the build brief; read both before
changing behaviour.

## Layout

| Path | What | Lands in a target as |
| --- | --- | --- |
| `SYSTEM.md` | compact lead instructions for any AI | `.discovery/_toolkit/SYSTEM.md` |
| `templates/lead/` | canonical lead flow | `.discovery/_toolkit/` |
| `templates/agents/` | tool-neutral role charters | `.discovery/_toolkit/roles/` |
| `skills/` | tool-neutral skills | `.discovery/_toolkit/skills/` |
| `templates/initiative/` | artifact templates used by `pex.sh new` | `.discovery/_toolkit/templates/initiative/` |
| `templates/config/` | per-project policy defaults | `.discovery/pex.config` |
| `templates/adapters/claude/files/` | thin Claude Code bindings | project root (`.claude/...`) |
| `scripts/` | state machine and checks | `scripts/pex/` |
| `test/` | no-LLM tests and fixtures | (not installed) |

## Rules for changes

- **Canonical text lives in one place.** Behaviour goes in the lead flow,
  charters, and skills. Adapter files only bind to a runtime and point back to
  the canonical files.
- **Everything is a configurable default.** A project-specific value belongs
  in `pex.config` with a documented default, never hard-coded in prose.
- **bash 3.2, sed, awk, find only.**
  - No associative arrays, `mapfile`, `sed -i`, or `case` inside `$(...)`.
  - Guard empty arrays with `${a[@]+"${a[@]}"}`.
  - Write `${var}` before a non-ASCII character.
  - Pass values to awk via `ENVIRON`.
- **The scaffolder never overwrites** and validates everything before its first
  write.
- **Honest limits.** Anything that depends on runtime enforcement stays marked
  UNVERIFIED until `docs/ACCEPTANCE-RUN.md` records an observed result.
- **Original text.** Do not paste third-party prompt text. If that ever
  becomes necessary, record it in `NOTICE.md` in the documented shape.
- A new init token (`__NAME__`) must be substituted in `bin/init.sh`, and
  `test/smoke.sh` must still find no leftover tokens.

## Tests

```sh
bash test/smoke.sh       # scaffolder and guard hook
bash test/structure.sh   # verify/trace scripts against good and bad fixtures
bash test/lifecycle.sh   # full state machine walk-through (routine, brownfield, sensitive)
bash test/invariants.sh  # rule presence and consistency across prose and adapters
```

None of them call a model. Run all four before proposing a change.
