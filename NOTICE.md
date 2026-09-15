# Notice and provenance

## Copied or substantially adapted third-party material

None. The prompts, role charters, skills, templates, scripts, and tests in this
release are original work written for this repository. This follows the
build-session decision to implement original equivalents instead of adapting
upstream text (see `docs/DECISIONS.md`).

If a later change copies or substantially adapts third-party text, add an entry
below in this exact shape, and keep the upstream license notice alongside the
copied material. `test/invariants.sh` checks every entry for these fields.

```text
### <local path>
Upstream-repository: <URL>
Upstream-path: <path>
Upstream-commit: <full SHA>
Retrieved: <YYYY-MM-DD>
License: <SPDX id>
Modifications: <summary>
```

## Design references (not copied)

- **anbturki/claude-toolkit**, commit `b61db7342a850c4ac612af56b17affc8c29648f3`
  (MIT). `README.md` names it as the research baseline. The ideas it was
  reviewed for:
  - bounded research with confidence labels;
  - alternatives before planning;
  - ADR and no-fabrication discipline;
  - independent architecture review;
  - a pre-implementation readiness check;
  - security audit reframed as design-time threat analysis.

  No file or passage from it is included. Its source was not fetched during the
  build session that produced this release.
- **agent-toolkit** v0.8.0, commit `2540481a4bb0583f0d98d7eba5d10ef761290ab4`:
  the downstream execution team. Its `.agents/T-<id>.md` contract is the
  handoff target of `pex.sh map`. It is referenced, not copied.
