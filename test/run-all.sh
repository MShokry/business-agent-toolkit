#!/usr/bin/env bash
# run-all.sh: every no-LLM test, in dependency order. Stops at the first failure.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
for t in smoke structure lifecycle invariants; do
  printf '\n== %s ==\n' "$t"
  bash "$HERE/$t.sh"
done
printf '\nrun-all: every suite passed\n'
