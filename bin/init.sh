#!/usr/bin/env bash
#
# BEGIN USAGE
# Scaffolds the pre-execution team into an existing project directory.
#
#   bin/init.sh --target <existing-directory> --project-name <name> --adapter claude
#               [--adapter <another>]... [--claude-model inherit]
#               [--allowed-providers <p1,p2>]
#               [--agent-toolkit-version <tag>] [--agent-toolkit-commit <sha>]
#
# Writes (never overwriting an existing file; it prints "skip (exists)" and
# continues, so re-running the same command is safe):
#
#   .discovery/pex.config              project defaults: data policy, diagrams,
#                                      handoff consumption, WIP, authority
#   .discovery/.toolkit-version        provenance stamp (written once)
#   .discovery/_toolkit/               tool-neutral lead flow, role charters,
#                                      skills, and initiative templates
#   scripts/pex/                       pex.sh, trace.sh, verify-*.sh (no LLM calls)
#   .claude/...                        thin Claude Code adapter (agents, /discover
#                                      command, skill wrappers, guard hook)
#
# At least one --adapter is required. This release implements only "claude";
# "codex" and "opencode" are recognized and refused before anything is written.
# Update/merge of an already-scaffolded project is out of scope for this
# release: re-running only adds files that are missing.
#
# Requires: bash, sed, find. No dependency installation, no network, no LLM.
# END USAGE

set -eu

TOOLKIT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

TARGET=""
PROJECT_NAME=""
ADAPTERS=""
CLAUDE_MODEL="inherit"
ALLOWED_PROVIDERS=""
TK_VERSION="unknown"
TK_COMMIT="unknown"

die() { printf 'init.sh: %s\n' "$*" >&2; exit 1; }
usage() { awk '/^# BEGIN USAGE$/ {f=1; next} /^# END USAGE$/ {f=0} f' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --target)                [ $# -ge 2 ] || die "--target needs a value"; TARGET="$2"; shift 2 ;;
    --project-name)          [ $# -ge 2 ] || die "--project-name needs a value"; PROJECT_NAME="$2"; shift 2 ;;
    --adapter)               [ $# -ge 2 ] || die "--adapter needs a value"; ADAPTERS="$ADAPTERS $2"; shift 2 ;;
    --claude-model)          [ $# -ge 2 ] || die "--claude-model needs a value"; CLAUDE_MODEL="$2"; shift 2 ;;
    --allowed-providers)     [ $# -ge 2 ] || die "--allowed-providers needs a value"; ALLOWED_PROVIDERS="$2"; shift 2 ;;
    --agent-toolkit-version) [ $# -ge 2 ] || die "--agent-toolkit-version needs a value"; TK_VERSION="$2"; shift 2 ;;
    --agent-toolkit-commit)  [ $# -ge 2 ] || die "--agent-toolkit-commit needs a value"; TK_COMMIT="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) die "unknown argument: $1 (try --help)" ;;
  esac
done

# --- validate everything before the first write -------------------------------------
[ -n "$TARGET" ] || die "--target is required"
[ -d "$TARGET" ] || die "target does not exist: $TARGET"
TARGET="$(cd "$TARGET" && pwd)"
[ "$TARGET" != "$TOOLKIT_ROOT" ] || die "refusing to scaffold into the toolkit's own checkout"
[ -n "$PROJECT_NAME" ] || die "--project-name is required"
[ -n "$ADAPTERS" ] || die "at least one --adapter is required (claude)"
for v in "$PROJECT_NAME" "$CLAUDE_MODEL" "$ALLOWED_PROVIDERS" "$TK_VERSION" "$TK_COMMIT"; do
  case "$v" in *"
"*) die "values may not contain newlines" ;; esac
done
ADAPTERS="$(printf '%s\n' $ADAPTERS | awk '!seen[$0]++' | tr '\n' ' ' | sed 's/ $//')"
for a in $ADAPTERS; do
  case "$a" in
    claude) ;;
    codex|opencode) die "adapter '$a' is part of the canonical design but not implemented in this release; nothing was written" ;;
    *) die "unknown adapter '$a' (supported: claude)" ;;
  esac
done
if [ -z "$ALLOWED_PROVIDERS" ]; then
  ALLOWED_PROVIDERS=""
  for a in $ADAPTERS; do
    case "$a" in claude) ALLOWED_PROVIDERS="${ALLOWED_PROVIDERS:+$ALLOWED_PROVIDERS,}anthropic" ;; esac
  done
fi
ADAPTER_LIST="$(printf '%s' "$ADAPTERS" | tr ' ' ',')"

sed_escape() { printf '%s' "$1" | sed -e 's/[\\|&]/\\&/g'; }
SED_ARGS=(
  -e "s|__PROJECT_NAME__|$(sed_escape "$PROJECT_NAME")|g"
  -e "s|__CLAUDE_MODEL__|$(sed_escape "$CLAUDE_MODEL")|g"
  -e "s|__ALLOWED_PROVIDERS__|$(sed_escape "$ALLOWED_PROVIDERS")|g"
  -e "s|__AGENT_TOOLKIT_VERSION__|$(sed_escape "$TK_VERSION")|g"
  -e "s|__AGENT_TOOLKIT_COMMIT__|$(sed_escape "$TK_COMMIT")|g"
  -e "s|__ADAPTERS__|$(sed_escape "$ADAPTER_LIST")|g"
)

FRESH=0
[ -f "$TARGET/.discovery/pex.config" ] || FRESH=1

WROTE=0
SKIPPED=0
render() { # $1 = source, $2 = destination, $3 = "raw" to copy verbatim; never overwrites
  if [ -e "$2" ]; then
    printf 'init.sh: skip (exists) %s\n' "$2"
    SKIPPED=$((SKIPPED + 1))
    return
  fi
  mkdir -p "$(dirname "$2")"
  if [ "${3:-}" = "raw" ]; then cp "$1" "$2"; else sed "${SED_ARGS[@]}" "$1" > "$2"; fi
  case "$2" in *.sh) chmod +x "$2" ;; esac
  printf 'init.sh: wrote %s\n' "$2"
  WROTE=$((WROTE + 1))
}

# Initiative templates are copied verbatim ("raw"): their tokens (such as
# __INITIATIVE_ID__ and __ALLOWED_PROVIDERS__) are filled by pex.sh new from the
# project's pex.config at that time, so later policy edits reach new initiatives.
render_tree() { # $1 = source dir, $2 = destination dir, $3 = optional "raw"; strips a trailing .tmpl
  local rel
  [ -d "$1" ] || return 0
  while IFS= read -r rel; do
    rel="${rel#./}"
    render "$1/$rel" "$2/${rel%.tmpl}" "${3:-}"
  done < <(cd "$1" && find . -type f | LC_ALL=C sort)
}

K="$TARGET/.discovery/_toolkit"
render "$TOOLKIT_ROOT/templates/config/pex.config.tmpl" "$TARGET/.discovery/pex.config"
render "$TOOLKIT_ROOT/SYSTEM.md" "$K/SYSTEM.md"
render_tree "$TOOLKIT_ROOT/templates/lead" "$K"
render_tree "$TOOLKIT_ROOT/templates/agents" "$K/roles"
render_tree "$TOOLKIT_ROOT/templates/initiative" "$K/templates/initiative" raw
# Skills and scripts are copied verbatim too: scripts contain the initiative
# token names as literal patterns, which init-time substitution would corrupt.
render_tree "$TOOLKIT_ROOT/skills" "$K/skills" raw
render_tree "$TOOLKIT_ROOT/scripts" "$TARGET/scripts/pex" raw
for a in $ADAPTERS; do
  render_tree "$TOOLKIT_ROOT/templates/adapters/$a/files" "$TARGET"
done

STAMP="$TARGET/.discovery/.toolkit-version"
if [ "$FRESH" -eq 1 ] && [ ! -f "$STAMP" ]; then
  {
    printf 'toolkit_sha: %s\n' "$(git -C "$TOOLKIT_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
    printf 'toolkit_version: %s\n' "$(sed -n 's/^## \(v[0-9][0-9.]*\).*/\1/p' "$TOOLKIT_ROOT/CHANGELOG.md" 2>/dev/null | head -1)"
    printf 'scaffolded: %s\n' "$(date +%F)"
    printf 'project_name: %s\n' "$PROJECT_NAME"
    printf 'adapters: %s\n' "$ADAPTER_LIST"
    printf 'claude_model: %s\n' "$CLAUDE_MODEL"
    printf 'agent_toolkit_version: %s\n' "$TK_VERSION"
    printf 'agent_toolkit_commit: %s\n' "$TK_COMMIT"
  } > "$STAMP"
  printf 'init.sh: wrote %s\n' "$STAMP"
fi

printf '\ninit.sh: done — %s written, %s skipped (existing files are never overwritten).\n' "$WROTE" "$SKIPPED"
case " $ADAPTERS " in
  *" claude "*)
    if grep -q 'pex-guard.sh' "$TARGET/.claude/settings.json" 2>/dev/null; then :; else
      cat <<MSG
init.sh: WARNING — .claude/settings.json already existed, so the pre-execution
         guard hook is NOT registered. Merge the "hooks" block from
         .discovery/_toolkit/adapters/claude/settings.hooks.json into it by hand.
MSG
    fi ;;
esac
cat <<MSG

Next steps:
  1. Review .discovery/pex.config: allowed providers, prohibited content,
     compliance frameworks, receipt sources. Commit it; it is project policy.
  2. Read .discovery/_toolkit/SYSTEM.md, then start the lead: in Claude Code run
     /discover <idea in plain language>.
  3. Permission boundaries are documented, not assumed: run the live checks in
     docs/ACCEPTANCE-RUN.md (in the toolkit repository) before relying on the
     guard hook.
MSG
