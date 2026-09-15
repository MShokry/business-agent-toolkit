#!/usr/bin/env bash
#
# BEGIN USAGE
# trace.sh: deterministic traceability check (Trace Graph Contract).
#
#   trace.sh --stage <requirements|design|delivery|handoff> <file-or-dir>...
#
# Directories are expanded to every *.md beneath them. Only level-two node
# headings and the field lines directly beneath them create nodes and edges
# (see scripts/nodes.awk); prose mentions never do.
#
# Exit 0 = no orphans or invalid links; 1 = structural problems listed;
# 2 = usage error. No LLM call, no network.
# END USAGE

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
. "$HERE/lib.sh"

STAGE=""
FILES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --stage) [ $# -ge 2 ] || pex_usage "$0"; STAGE="$2"; shift 2 ;;
    -h|--help) pex_usage "$0" ;;
    *)
      if [ -d "$1" ]; then
        while IFS= read -r f; do FILES+=("$f"); done < <(find "$1" -type f -name '*.md' | LC_ALL=C sort)
      elif [ -f "$1" ]; then
        FILES+=("$1")
      else
        printf 'trace: no such file or directory: %s\n' "$1" >&2; exit 2
      fi
      shift ;;
  esac
done
[ -n "$STAGE" ] || pex_usage "$0"
[ "${#FILES[@]}" -gt 0 ] || { printf 'trace: no Markdown files to check\n' >&2; exit 2; }

TSV="$(mktemp "${TMPDIR:-/tmp}/pex-trace.XXXXXX")"
trap 'rm -f "$TSV"' EXIT
awk -f "$PEX_NODES_AWK" "${FILES[@]}" > "$TSV"
awk -v stage="$STAGE" -f "$HERE/trace.awk" "$TSV"
