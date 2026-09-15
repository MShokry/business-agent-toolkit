# trace.awk: Trace Graph Contract cardinalities over nodes.awk output.
#
# Invoked by trace.sh as: awk -F'\t' -v stage=<stage> -f trace.awk <nodes-tsv>
# Stages are cumulative: requirements (gate 2) < design (4) < delivery (5) <
# handoff (6). A check that needs a node type which does not exist yet at an
# earlier stage is only applied from the stage where that type is required, so
# optional node types never have to be fabricated to satisfy an earlier gate.
#
# This checks structure only. It cannot tell whether a requirement is correct,
# a slice is well chosen, or evidence is persuasive.

BEGIN {
  FS = "\t"
  rank["requirements"] = 2; rank["design"] = 4; rank["delivery"] = 5; rank["handoff"] = 6
  if (!(stage in rank)) {
    printf "trace: unknown stage '%s' (requirements|design|delivery|handoff)\n", stage > "/dev/stderr"
    badstage = 1
    exit 2
  }
  S = rank[stage]
  valid = "^(GOAL|OUTCOME|BR|FR|NFR|CON|RISK|VER|DEC|ADR|SLICE|TASK)-[0-9][0-9][0-9]+$"
  errors = 0
  n = 0
}

function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function typ(x) { return substr(x, 1, index(x, "-") - 1) }
function base(p,  k, a) { k = split(p, a, "/"); return a[k] }
function err(x, msg) {
  errors++
  if (x == "") printf "trace: %s\n", msg
  else printf "trace: %s %s — %s\n", where[x], x, msg
}

$1 == "NODE" {
  x = $2
  if (x in where) {
    # The same decision record snapshotted into several bundles is one node.
    if (!(typ(x) == "DEC" && base(file[x]) == x ".md" && base($3) == x ".md"))
      dupe[x] = dupe[x] " " where[x]
  } else {
    order[++n] = x
  }
  where[x] = $3 ":" $4
  file[x] = $3
  next
}
$1 == "FIELD" { fld[$2, $3] = trim($4); has[$2, $3] = 1; next }
$1 == "SFIELD" {
  if ($3 ~ /^Record [0-9]+/ && $4 == "Status") recstatus[$2] = trim($5)
  next
}
$1 == "BADID" {
  errors++
  printf "trace: %s:%s invalid node heading '%s' (expected PREFIX-NNN with a known prefix)\n", $2, $3, $4
  next
}

# Parse one list-valued field into lst[x, key, i]; count in cnt[x, key].
function parse(x, key,   v, m, a, j, y, c) {
  cnt[x, key] = 0
  if (!((x, key) in has)) return
  v = fld[x, key]
  if (v == "") { err(x, key ": empty (write none only where no edge is allowed)"); return }
  if (v == "none") return
  m = split(v, a, ",")
  c = 0
  for (j = 1; j <= m; j++) {
    y = trim(a[j])
    if (y !~ valid) { err(x, key ": '" y "' is not a valid id"); continue }
    if (!(y in where)) { err(x, key ": unknown id " y); continue }
    lst[x, key, ++c] = y
    edge[x, y] = 1
    if (key == "Links") linkedby[y] = linkedby[y] " " x
    if (key == "Verification") verifiedby[y] = verifiedby[y] " " x
  }
  cnt[x, key] = c
}

function ct(x, key, re,   i, c) {
  c = 0
  for (i = 1; i <= cnt[x, key]; i++) if (typ(lst[x, key, i]) ~ re) c++
  return c
}

function decstatus(d) { return (d in recstatus) ? recstatus[d] : fld[d, "Status"] }

function deferred_ok(x,   v, d, reason) {
  if (!((x, "Deferred") in has)) return 0
  v = fld[x, "Deferred"]
  if (v == "" || v == "none") return 0
  d = v; sub(/ .*/, "", d)
  reason = ""
  if (index(v, " - ") > 0) reason = trim(substr(v, index(v, " - ") + 3))
  if (d !~ /^DEC-/ || !(d in where)) { err(x, "Deferred must cite an existing DEC: 'DEC-NNN - reason'"); return 0 }
  if (reason == "") { err(x, "Deferred " d " has no reason"); return 0 }
  if (decstatus(d) != "decided") { err(x, "Deferred cites " d ", which is not a decided human decision"); return 0 }
  return 1
}

function linked_by_type(x, re,   m, a, j) {
  m = split(linkedby[x], a, " ")
  for (j = 1; j <= m; j++) if (typ(a[j]) ~ re) return 1
  return 0
}

function fr_verified(br,   m, a, j) {
  m = split(linkedby[br], a, " ")
  for (j = 1; j <= m; j++) if (typ(a[j]) == "FR" && ct(a[j], "Verification", "^VER$") > 0) return 1
  return 0
}

function not_applicable(s, x,   v, m, a, j, item, d, reason) {
  if (!((s, "Not-applicable") in has)) return 0
  v = fld[s, "Not-applicable"]
  m = split(v, a, ";")
  for (j = 1; j <= m; j++) {
    item = trim(a[j])
    d = item; sub(/ .*/, "", d)
    if (d != x) continue
    reason = ""
    if (index(item, " - ") > 0) reason = trim(substr(item, index(item, " - ") + 3))
    if (reason == "") { err(s, "Not-applicable " x " has no reason"); return 0 }
    return 1
  }
  return 0
}

END {
  if (badstage) exit 2

  for (x in dupe) err(x, "duplicate id (also defined at" dupe[x] ")")

  for (i = 1; i <= n; i++) {
    x = order[i]
    parse(x, "Links")
    parse(x, "Verification")
  }

  outcomes = 0; reqs = 0; verified = 0; sliced = 0; tasks = 0
  for (i = 1; i <= n; i++) {
    x = order[i]
    t = typ(x)
    g = fld[x, "Owning-gate"]
    if (g !~ /^[1-6]$/) err(x, "Owning-gate must be 1..6 (got '" g "')")

    for (j = 1; j <= cnt[x, "Verification"]; j++)
      if (typ(lst[x, "Verification", j]) != "VER") err(x, "Verification may list only VER ids (got " lst[x, "Verification", j] ")")

    if (t == "OUTCOME") {
      outcomes++
      if (ct(x, "Links", "^GOAL$") < 1) err(x, "must link to its GOAL")
    } else if (t == "BR") {
      if (ct(x, "Links", "^OUTCOME$") < 1) err(x, "must link to at least one OUTCOME")
    } else if (t == "FR") {
      if (ct(x, "Links", "^BR$") < 1) err(x, "must link to at least one BR")
    } else if (t ~ /^(NFR|CON|RISK)$/) {
      if (ct(x, "Links", "^(OUTCOME|BR|FR)$") < 1) err(x, "must link to at least one OUTCOME, BR or FR")
    }

    if (t ~ /^(BR|FR|NFR|CON|RISK)$/) {
      reqs++
      ok = ct(x, "Verification", "^VER$") > 0
      if (!ok && t == "BR") ok = fr_verified(x)
      if (!ok) ok = deferred_ok(x)
      if (ok) verified++
      else err(x, "no planned Verification (VER-) and no human-approved 'Deferred: DEC-NNN - reason'")
    }

    if (t == "VER") {
      if (verifiedby[x] == "" && ct(x, "Links", "^(BR|FR|NFR|CON|RISK|TASK)$") < 1)
        err(x, "orphan verification: no requirement, risk or task lists it and it links to none")
    }

    if (S >= 4 && t == "ADR") {
      if (ct(x, "Links", "^(BR|FR|NFR|CON|RISK)$") < 1) err(x, "must link to at least one BR/FR/NFR/CON/RISK driver")
      gd = fld[x, "Governing-decision"]
      if (gd !~ /^DEC-/ || !(gd in where)) err(x, "Governing-decision must name an existing DEC (got '" gd "')")
      else if (decstatus(gd) != "decided") err(x, "governing decision " gd " is not decided")
      if (S >= 5 && !linked_by_type(x, "^SLICE$") && !deferred_ok(x))
        err(x, "no SLICE consumes it and no human-approved Deferred")
    }

    if (S >= 5 && t ~ /^(BR|FR|NFR|CON|RISK)$/) {
      if (linked_by_type(x, "^SLICE$")) sliced++
      else if (!deferred_ok(x)) err(x, "no SLICE links it and no human-approved Deferred")
    }

    if (S >= 5 && t == "SLICE") {
      if (ct(x, "Links", "^OUTCOME$") < 1) err(x, "must link to an OUTCOME")
      if (ct(x, "Links", "^(BR|FR)$") < 1) err(x, "must link to at least one BR or FR")
      # Applicability: a constraint, NFR, risk or ADR applies to this slice when
      # it shares a linked node with it. Link it, or record why it does not apply.
      for (k = 1; k <= n; k++) {
        y = order[k]
        if (typ(y) !~ /^(NFR|CON|RISK|ADR)$/) continue
        if (typ(y) == "ADR" && S < 5) continue
        applies = ""
        for (j = 1; j <= cnt[y, "Links"]; j++)
          if (edge[x, lst[y, "Links", j]]) { applies = lst[y, "Links", j]; break }
        if (applies != "" && !edge[x, y] && !not_applicable(x, y))
          err(x, y " applies (shares " applies ") — add it to Links or record 'Not-applicable: " y " - reason'")
      }
    }

    if (S >= 6 && t == "TASK") {
      tasks++
      if (ct(x, "Links", "^SLICE$") != 1) err(x, "must link to exactly one SLICE")
      if (ct(x, "Links", "^(BR|FR|NFR|CON|RISK)$") < 1) err(x, "must link to at least one requirement or risk")
      if (ct(x, "Verification", "^VER$") < 1) err(x, "needs at least one observable Verification (VER-)")
    }
  }

  if (outcomes < 1) err("", "initiative has no OUTCOME")

  if (errors > 0) {
    printf "trace: FAILED — %d structural problem(s) at stage %s\n", errors, stage
    exit 1
  }
  printf "trace: ok — stage=%s nodes=%d outcomes=%d requirements=%d verified=%d sliced=%d tasks=%d\n", stage, n, outcomes, reqs, verified, sliced, tasks
}
