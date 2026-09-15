#!/usr/bin/env bash
#
# BEGIN USAGE
# verify-evidence.sh: structural check of evidence records (SRC-NNN.md).
#
#   verify-evidence.sh <file-or-dir>...
#
# Each record needs its source fields (type, location, date, confidence,
# data-handling), a verbatim Quotation section kept separate from Analysis, a
# Conflicts and incentives section, and an Embedded instructions section that
# records directives found in the source (or "None found"). Every record is
# also scanned for obvious secret patterns; matches are reported by line
# number only, never echoed.
#
# The scan is a heuristic floor, not proof that prohibited content is absent,
# and nothing here can tell whether an embedded instruction was obeyed; that is
# a live acceptance check. Exit 0 pass, 1 findings, 2 usage.
# END USAGE

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
. "$HERE/lib.sh"

[ $# -gt 0 ] || pex_usage "$0"
case "$1" in -h|--help) pex_usage "$0" ;; esac

FILES=()
for p in "$@"; do
  if [ -d "$p" ]; then
    while IFS= read -r f; do FILES+=("$f"); done < <(find "$p" -type f -name 'SRC-*.md' | LC_ALL=C sort)
  elif [ -f "$p" ]; then
    FILES+=("$p")
  else
    printf 'verify: no such file or directory: %s\n' "$p"; exit 2
  fi
done

FAIL=0
for f in ${FILES[@]+"${FILES[@]}"}; do
  id="$(basename "$f" .md)"
  printf '%s' "$id" | grep -qE '^SRC-[0-9]{3,}$' || { printf 'verify: %s is not named SRC-NNN.md\n' "$f"; FAIL=1; continue; }
  head -1 "$f" | grep -qE "^# $id( - .+)?$" || { printf 'verify: %s must open with "# %s - <title>"\n' "$f" "$id"; FAIL=1; }
  if grep -q '{{' "$f"; then printf 'verify: %s has unresolved placeholders\n' "$f"; FAIL=1; fi
  for k in Source-type Location Date Confidence Data-handling; do
    [ -n "$(pex_field "$f" "$k")" ] || { printf 'verify: %s missing or empty field %s\n' "$f" "$k"; FAIL=1; }
  done
  pex_field "$f" Confidence | grep -qxE 'high|medium|low' || { printf 'verify: %s Confidence must be high, medium or low\n' "$f"; FAIL=1; }
  grep -qxF '## Quotation' "$f" || { printf 'verify: %s missing "## Quotation"\n' "$f"; FAIL=1; }
  if ! pex_section_body "$f" Quotation | grep -qE '^[[:space:]]*(>|")'; then
    printf 'verify: %s Quotation holds no verbatim excerpt (lines starting with > or ")\n' "$f"; FAIL=1
  fi
  if pex_section_body "$f" Quotation | grep -vE '^[[:space:]]*$' | grep -qvE '^[[:space:]]*(>|"|- ")'; then
    printf 'verify: %s Quotation mixes analysis with quotes; move commentary to "## Analysis"\n' "$f"; FAIL=1
  fi
  pex_check_sections "$f" "Analysis" "Conflicts and incentives" "Embedded instructions" || FAIL=1
  if ! pex_scan_prohibited "$f"; then FAIL=1; fi
done

if [ "$FAIL" -ne 0 ]; then printf 'verify-evidence: FAILED\n'; exit 1; fi
printf 'verify-evidence: ok — %s record(s)\n' "${#FILES[@]}"
