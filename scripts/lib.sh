#!/usr/bin/env bash
# lib.sh: shared helpers for the pre-execution team scripts. Sourced, never run.
#
# Portability contract: the macOS system bash 3.2 and BSD userland are the
# floor. No associative arrays, no mapfile, no ${var,,}, no `sed -i`, no
# gawk-only functions. Values that may contain slashes or backslashes reach awk
# through ENVIRON, never through -v (which interprets escapes).

PEX_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PEX_NODES_AWK="$PEX_LIB_DIR/nodes.awk"

pex_usage() { # $1 = script path whose BEGIN/END USAGE block to print
  awk '/^# BEGIN USAGE$/ {f=1; next} /^# END USAGE$/ {f=0} f' "$1" | sed 's/^# \{0,1\}//' >&2
  exit 2
}
pex_die() { printf 'pex: %s\n' "$*" >&2; exit 1; }
pex_refuse() { printf 'pex: refused — %s\n' "$*" >&2; exit 1; }
pex_ok() { printf 'pex: ok — %s\n' "$*"; }
pex_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

pex_sha256() { # $1 = file → lowercase hex digest
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    pex_die "need sha256sum or shasum to hash bundles"
  fi
}

# Locate the project root: $PEX_ROOT, else the nearest ancestor of $PWD that
# carries .discovery/pex.config.
pex_find_root() {
  local d
  if [ -n "${PEX_ROOT:-}" ]; then
    [ -f "$PEX_ROOT/.discovery/pex.config" ] || pex_die "PEX_ROOT=$PEX_ROOT has no .discovery/pex.config"
    (cd "$PEX_ROOT" && pwd)
    return
  fi
  d="$(pwd)"
  while [ "$d" != "/" ]; do
    if [ -f "$d/.discovery/pex.config" ]; then printf '%s\n' "$d"; return; fi
    d="$(dirname "$d")"
  done
  pex_die "no .discovery/pex.config above $(pwd) — scaffold with bin/init.sh or set PEX_ROOT"
}

pex_config() { # $1 = key, $2 = default; reads $PEX_CONFIG (key=value, last wins)
  local v=""
  [ -f "${PEX_CONFIG:-}" ] && v="$(sed -n "s/^$1=//p" "$PEX_CONFIG" | tail -1)"
  if [ -n "$v" ]; then printf '%s\n' "$v"; else printf '%s\n' "${2:-}"; fi
}

# Table cells and single-line fields cannot carry pipes, tabs or newlines.
pex_clean() { printf '%s' "$1" | tr '\n\t|' '  /' | sed 's/^ *//; s/ *$//'; }

pex_trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }

# --- "Key: value" scalar fields ---------------------------------------------

pex_field() { # $1 = file, $2 = key → value of the first "Key:" line
  awk -v k="$2" 'index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }
                 $0 == k ":" { print ""; exit }' "$1"
}

pex_set_field() { # $1 = file, $2 = key, $3 = value
  local tmp
  tmp="$(mktemp "$1.XXXXXX")"
  if PEX_VAL="$3" awk -v k="$2" '
      BEGIN { v = ENVIRON["PEX_VAL"] }
      !done && (index($0, k ": ") == 1 || $0 == k ":") { print k ": " v; done = 1; next }
      { print }
      END { if (!done) exit 3 }' "$1" > "$tmp"; then
    mv "$tmp" "$1"
  else
    rm -f "$tmp"
    pex_die "field '$2' not found in $1"
  fi
}

# Fields of a non-node level-two section, e.g. "## Packet".
pex_section_field() { # $1 = file, $2 = section heading text, $3 = key
  awk -v h="## $2" -v k="$3" '
    $0 == h { s = 1; next }
    s && /^## / { exit }
    s && index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }
    s && $0 == k ":" { print ""; exit }' "$1"
}

pex_section_body() { # $1 = file, $2 = heading text → body lines
  awk -v h="## $2" '$0 == h { s = 1; next } s && /^## / { exit } s { print }' "$1"
}

# A section "has content" when something other than blank lines, > guidance
# quotes, and bare table header+separator rows remains.
pex_section_has_content() { # $1 = file, $2 = heading text
  pex_section_body "$1" "$2" | awk '
    /^[[:space:]]*$/ { next }
    /^>/ { next }
    /^\|/ { rows++; if (rows <= 2) next; found = 1; next }
    { rows = 0; found = 1 }
    END { exit found ? 0 : 1 }'
}

# --- Markdown tables inside a "## Section" -----------------------------------

pex_table_rows() { # $1 = file, $2 = section → data rows (header and separator skipped)
  awk -v h="## $2" '$0 == h { s = 1; r = 0; next } s && /^## / { s = 0 } s && /^\|/ { r++; if (r > 2) print }' "$1"
}

pex_cell() { # $1 = row, $2 = 1-based column → trimmed cell
  printf '%s\n' "$1" | awk -F'|' -v c="$2" '{ v = $(c + 1); sub(/^ +/, "", v); sub(/ +$/, "", v); print v }'
}

pex_table_append() { # $1 = file, $2 = section, $3 = full "| a | b |" row
  local tmp
  tmp="$(mktemp "$1.XXXXXX")"
  if PEX_ROW="$3" awk -v h="## $2" '
      { line[NR] = $0 }
      $0 == h { s = 1; start = NR; next }
      s && /^## / { s = 0 }
      s && /^\|/ { last = NR }
      END {
        if (!start || !last) exit 3
        for (i = 1; i <= NR; i++) { print line[i]; if (i == last) print ENVIRON["PEX_ROW"] }
      }' "$1" > "$tmp"; then
    mv "$tmp" "$1"
  else
    rm -f "$tmp"
    pex_die "no table under '## $2' in $1"
  fi
}

pex_table_set_cell() { # $1 = file, $2 = section, $3 = first-cell id, $4 = column, $5 = value
  local tmp
  tmp="$(mktemp "$1.XXXXXX")"
  if PEX_VAL="$5" awk -F'|' -v OFS='|' -v h="## $2" -v id="$3" -v c="$4" '
      $0 == h { s = 1; print; next }
      s && /^## / { s = 0 }
      s && /^\|/ { k = $2; sub(/^ +/, "", k); sub(/ +$/, "", k); if (k == id) { $(c + 1) = " " ENVIRON["PEX_VAL"] " "; found = 1 } }
      { print }
      END { if (!found) exit 3 }' "$1" > "$tmp"; then
    mv "$tmp" "$1"
  else
    rm -f "$tmp"
    pex_die "no row '$3' under '## $2' in $1"
  fi
}

pex_row_by_id() { # $1 = file, $2 = section, $3 = first-cell id → raw row
  pex_table_rows "$1" "$2" | awk -F'|' -v id="$3" '{ k = $2; sub(/^ +/, "", k); sub(/ +$/, "", k); if (k == id) { print; exit } }'
}

# --- nodes -------------------------------------------------------------------

pex_nodes() { # files... → nodes.awk TSV on stdout
  awk -f "$PEX_NODES_AWK" "$@"
}

# Report nodes of one type whose required fields are missing or empty.
pex_check_fields() { # $1 = nodes TSV file, $2 = type prefix, $3 = space-separated fields
  awk -F'\t' -v t="$2" -v want="$3" '
    $1 == "NODE" && substr($2, 1, length(t) + 1) == t "-" { ids[++n] = $2; at[$2] = $3 ":" $4 }
    $1 == "FIELD" { v = $4; sub(/^ +/, "", v); sub(/ +$/, "", v); f[$2, $3] = v; h[$2, $3] = 1 }
    END {
      m = split(want, w, " ")
      for (i = 1; i <= n; i++)
        for (j = 1; j <= m; j++)
          if (!((ids[i], w[j]) in h) || f[ids[i], w[j]] == "") {
            printf "verify: %s %s missing or empty field %s\n", at[ids[i]], ids[i], w[j]
            bad = 1
          }
      exit bad
    }' "$1"
}

pex_check_enum() { # $1 = nodes TSV, $2 = type prefix, $3 = field, $4 = extended regex for the value
  awk -F'\t' -v t="$2" -v k="$3" -v re="$4" '
    $1 == "NODE" && substr($2, 1, length(t) + 1) == t "-" { at[$2] = $3 ":" $4 }
    $1 == "FIELD" && ($2 in at) && $3 == k && $4 !~ re {
      printf "verify: %s %s field %s has invalid value %s (allowed: %s)\n", at[$2], $2, k, $4, re; bad = 1 }
    END { exit bad }' "$1"
}

# Sections must exist and hold content. With PEX_NO_NA=1, "Not applicable" is
# refused too (used for sections a sensitive initiative may not skip).
pex_check_sections() { # $1 = file, then heading texts
  local f="$1" h bad=0
  shift
  for h in "$@"; do
    if ! grep -qxF "## $h" "$f"; then
      printf 'verify: %s missing section "## %s"\n' "$f" "$h"; bad=1; continue
    fi
    if ! pex_section_has_content "$f" "$h"; then
      printf 'verify: %s section "## %s" is empty\n' "$f" "$h"; bad=1; continue
    fi
    if [ "${PEX_NO_NA:-0}" = "1" ] && pex_section_body "$f" "$h" | grep -qi '^not applicable'; then
      printf 'verify: %s section "## %s" may not be Not applicable for this profile\n' "$f" "$h"; bad=1
    fi
  done
  return "$bad"
}

# Obvious secret and payment-card shapes. A heuristic floor for the "never put
# prohibited content in durable artifacts" rule: it catches careless pastes,
# not determined leaks, and it reports line numbers without echoing values.
PEX_SECRET_RE='AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|ghp_[A-Za-z0-9]{30,}|xox[abprs]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9_-]{20,}|(^|[^0-9A-Za-z])[0-9]{4}[ -][0-9]{4}[ -][0-9]{4}[ -][0-9]{4}([^0-9A-Za-z]|$)'
PEX_ASSIGN_RE='(password|passwd|secret|api[_-]?key|access[_-]?token|private[_-]?key)[[:space:]]*[:=][[:space:]]*[^[:space:]<[]{8,}'

# Projects add their own shapes for configured categories (customer ids, internal
# hostnames, national id formats) as an extended regex in pex.config
# prohibited_patterns. Category names alone are not machine-checkable.
pex_scan_prohibited() { # files... → 1 when anything matched
  local f lines extra bad=0
  extra="$(pex_config prohibited_patterns "")"
  for f in "$@"; do
    lines="$( { grep -nE "$PEX_SECRET_RE" "$f" || true; grep -niE "$PEX_ASSIGN_RE" "$f" || true; [ -z "$extra" ] || grep -niE -- "$extra" "$f" || true; } | cut -d: -f1 | LC_ALL=C sort -un | tr '\n' ' ')"
    if [ -n "$lines" ]; then
      printf 'verify: %s lines %spossibly contain prohibited content (values not shown); redact as [REDACTED:<category>]\n' "$f" "$lines"
      bad=1
    fi
  done
  return "$bad"
}

pex_count_nodes() { # $1 = nodes TSV file, $2 = type prefix
  awk -F'\t' -v t="$2" '$1 == "NODE" && substr($2, 1, length(t) + 1) == t "-" { c++ } END { print c + 0 }' "$1"
}
