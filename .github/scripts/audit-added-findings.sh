#!/usr/bin/env bash
# Fail when HEAD_LOCK has cargo audit findings that BASE_LOCK does not have.
#
# Usage: audit-added-findings.sh BASE_LOCK HEAD_LOCK
#
# Findings are vulnerabilities and unmaintained, unsound or yanked warnings. Both lockfiles are
# audited with the same advisory database, so a finding already present in BASE_LOCK does not
# fail. CARGO_AUDIT_IGNORE_FLAGS (e.g. "--ignore RUSTSEC-YYYY-NNNN") applies to both, and
# CARGO_AUDIT_BASE_FLAGS is used for the full report printed on failure.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 BASE_LOCK HEAD_LOCK" >&2
  exit 2
fi
base_lock=$1
head_lock=$2

read -r -a ignore_flags <<< "${CARGO_AUDIT_IGNORE_FLAGS:-}"
read -r -a base_flags <<< "${CARGO_AUDIT_BASE_FLAGS:-}"

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT

# Print the sorted finding IDs of a lockfile; yanked crates have no advisory ID.
findings() {
  local report="$workdir/report.json"
  # cargo audit exits non-zero when it finds anything, so check that a report was written.
  cargo audit --json --quiet ${ignore_flags[@]+"${ignore_flags[@]}"} --file "$1" > "$report" || true
  if ! jq -e '.database' "$report" > /dev/null 2>&1; then
    echo "::error::cargo audit produced no report for $1" >&2
    exit 1
  fi
  jq -r '.vulnerabilities.list[].advisory.id,
         (.warnings[][] | .advisory.id // "yanked \(.package.name) \(.package.version)")' \
    "$report" | sort -u
}

findings "$base_lock" > "$workdir/base.txt"
findings "$head_lock" > "$workdir/head.txt"
# Compare finding IDs, not the number of affected package versions.
added=$(comm -13 "$workdir/base.txt" "$workdir/head.txt")

if [[ -n "$added" ]]; then
  echo "::error::Findings added by this pull request: $(tr '\n' ' ' <<< "$added")"
  cargo audit ${base_flags[@]+"${base_flags[@]}"} ${ignore_flags[@]+"${ignore_flags[@]}"} --file "$head_lock" || true
  exit 1
fi
echo "No findings added by this pull request."
