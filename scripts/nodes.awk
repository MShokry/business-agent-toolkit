# nodes.awk: the single parser for the Link Syntax Contract (BUILD-SPEC.md).
#
# Every script that needs graph nodes, machine fields, or placeholders reads
# this parser's output instead of grepping Markdown itself, so "what counts as
# an edge" has exactly one definition.
#
# Output is tab-separated, one record per line:
#   NODE        <id> <file> <line> <title>
#   FIELD       <id> <key> <value>            contiguous "Key: value" lines directly under the heading
#   SUB         <id> <subtitle>               a ### subsection inside a node
#   SFIELD      <id> <subtitle> <key> <value> "Key: value" or "- Key: value" inside that subsection
#   ROW         <id> <subtitle> <raw line>    table lines inside that subsection
#   BADID       <file> <line> <heading>       a level-two heading shaped like an id that is not valid
#   PLACEHOLDER <file> <line> <text>          an unresolved {{...}} anywhere, fences included
#
# Rules that make prose unable to fake an edge:
#   - only level-two headings of the form "## PREFIX-NNN[ - title]" open a node;
#   - node fields are the contiguous field lines immediately below the heading;
#     a "Links:" line anywhere later in the section is prose, not an edge;
#   - fenced code blocks never produce nodes, fields, or rows.
#
# Portable awk only (onetrue awk / mawk / gawk): no gensub, no match() arrays.

BEGIN {
  OFS = "\t"
  valid = "^(GOAL|OUTCOME|BR|FR|NFR|CON|RISK|VER|DEC|ADR|SLICE|TASK)-[0-9][0-9][0-9]+$"
}

function clean(s) { gsub(/\t/, " ", s); sub(/\r$/, "", s); return s }
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function iskey(s) { return s ~ /^[A-Z][A-Za-z\/ -]*:( |$)/ }
function keyof(s,  k) { k = s; sub(/:.*/, "", k); return k }
function valof(s, k) { return trim(substr(s, length(k) + 2)) }

FNR == 1 { id = ""; subt = ""; inblock = 0; fence = 0 }

{ line = clean($0) }

index(line, "{{") > 0 { print "PLACEHOLDER", FILENAME, FNR, line }

line ~ /^[ \t]*```/ { fence = !fence; next }
fence { next }

line ~ /^# / { id = ""; subt = ""; inblock = 0; next }

line ~ /^## / {
  heading = substr(line, 4)
  tok = heading
  sub(/ .*/, "", tok)
  title = ""
  if (index(heading, " - ") > 0) title = substr(heading, index(heading, " - ") + 3)
  subt = ""
  if (tok ~ valid) {
    id = tok
    inblock = 1
    print "NODE", id, FILENAME, FNR, title
  } else {
    id = ""
    inblock = 0
    if (tok ~ /^[A-Z]+-[0-9]/) print "BADID", FILENAME, FNR, heading
  }
  next
}

id == "" { next }

line ~ /^### / {
  inblock = 0
  subt = trim(substr(line, 5))
  print "SUB", id, subt
  next
}

subt == "" {
  if (inblock) {
    if (iskey(line)) {
      k = keyof(line)
      print "FIELD", id, k, valof(line, k)
    } else {
      inblock = 0
    }
  }
  next
}

{
  l2 = line
  sub(/^[ \t]*- /, "", l2)
  if (iskey(l2)) {
    k = keyof(l2)
    print "SFIELD", id, subt, k, valof(l2, k)
  } else if (line ~ /^\|/) {
    print "ROW", id, subt, line
  }
}
