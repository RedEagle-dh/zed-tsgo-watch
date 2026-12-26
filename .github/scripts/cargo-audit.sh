#!/usr/bin/env bash
# Cargo dependency audit, part of the shared maintenance standard (.github/MAINTENANCE.md).
# The Rust counterpart of bun-audit.sh. Identical in every Rust repository.
#
# Checks every Cargo.lock in the repository against the RustSec advisory database. Only
# vulnerabilities count; warnings (unmaintained, unsound or yanked crates) never fail it.
#
#   cargo-audit.sh gate   With BASE_SHA or BASE_REF: fail only when vulnerabilities at or above
#                         AUDIT_LEVEL are new compared with the Cargo.lock files of that base.
#                         Without a base: fail on any vulnerability at or above AUDIT_LEVEL.
#                         Runs as a step in the CI workflow.
#
# Environment:
#   AUDIT_LEVEL     low | medium | high | critical (default: high), from the advisory's CVSS
#                   score. Advisories without a CVSS score count at every level.
#   AUDIT_IGNORE    space-separated advisory IDs to ignore, e.g. "RUSTSEC-2024-0001", in
#                   addition to the IDs in .github/audit-ignore (one per line, # comments)
#   BASE_SHA        gate: commit to compare with
#   BASE_REF        gate: branch to compare with when BASE_SHA is empty
set -euo pipefail
export LC_ALL=C

level=${AUDIT_LEVEL:-high}
summary=${GITHUB_STEP_SUMMARY:-/dev/stderr}
# Yanked crates are only warnings; skipping the check saves a crates.io index lookup.
audit_args=(--no-yanked --color never)
# Advisories without a fix yet. The file is the place for them: CI and the nightly job both read it.
ignore_ids=${AUDIT_IGNORE:-}
if [[ -f .github/audit-ignore ]]; then
  ignore_ids+=" $(sed 's/#.*//' .github/audit-ignore | tr -s '[:space:]' ' ')"
fi
for id in $ignore_ids; do
  audit_args+=(--ignore "$id")
done
rank='def rank: {"none": 0, "low": 1, "medium": 2, "moderate": 2, "high": 3, "critical": 4, "unrated": 5}[.] // 0;'

# The Cargo.lock files tracked in the working tree, or in commit $1.
lockfiles() {
  if [[ -n ${1:-} ]]; then
    git ls-tree -r --name-only "$1"
  else
    git ls-files
  fi | grep -E '(^|/)Cargo\.lock$' || true
}

# cargo audit's JSON report for the lockfile $1. Every vulnerability gets a "severity" from its
# CVSS score, which only the SARIF report carries ("unrated" when the advisory has none).
report() {
  local file=$1 json sarif rc=0 err
  err=$(mktemp)
  json=$(cargo audit --json --file "$file" "${audit_args[@]}" 2>"$err") || rc=$?
  if ! jq -e '.vulnerabilities.list | type == "array"' >/dev/null 2>&1 <<<"$json"; then
    echo "::error::cargo audit did not return a report for $file (exit $rc)" >&2
    cat "$err" >&2
    return 2
  fi
  sarif=$(cargo audit --format sarif --no-fetch --file "$file" "${audit_args[@]}" 2>/dev/null) || true
  if ! jq -e '.runs | type == "array"' >/dev/null 2>&1 <<<"$sarif"; then
    echo "::warning::cargo audit returned no SARIF report for $file; every advisory counts as unrated" >&2
    sarif='{"runs": []}'
  fi
  jq --argjson sarif "$sarif" '
    ([$sarif.runs[].tool.driver.rules[]?
      | {key: .id, value: (.properties["security-severity"] // empty | tonumber)}] | from_entries) as $scores
    | .vulnerabilities.list |= map(.severity = ($scores[.advisory.id] as $score
        | if $score == null then "unrated"
          elif $score >= 9 then "critical"
          elif $score >= 7 then "high"
          elif $score >= 4 then "medium"
          elif $score > 0 then "low"
          else "none" end))' <<<"$json"
}

# One sorted line per vulnerability at or above $level in the lockfiles $2... below directory $1:
# lockfile, advisory ID, crate, severity, title (tab-separated).
advisories() {
  local dir=$1 file json
  shift
  for file in "$@"; do
    json=$(report "$dir/$file") || return
    jq -r --arg file "$file" --arg level "$level" "$rank"'
      .vulnerabilities.list[]
      | select((.severity | rank) >= ($level | rank))
      | [$file, .advisory.id, .package.name, .severity, (.advisory.title | gsub("[\t\n]"; " "))] | @tsv' <<<"$json"
  done | sort -u
}

# Markdown table from advisories() lines on stdin.
table() {
  printf '| Severity | Crate | Lockfile | Advisory |\n| --- | --- | --- | --- |\n'
  while IFS=$'\t' read -r file id crate sev title; do
    [[ -n $file ]] || continue
    # shellcheck disable=SC2016 # backticks are Markdown
    printf '| %s | `%s` | `%s` | [%s](https://rustsec.org/advisories/%s) %s |\n' \
      "$sev" "$crate" "$file" "$id" "$id" "${title//|/\\|}"
  done
}

count() {
  grep -c . <<<"$1" || true
}

gate() {
  local current base base_list new base_dir
  local -a files base_files
  mapfile -t files < <(lockfiles)
  if [[ ${#files[@]} -eq 0 ]]; then
    echo "::error::No Cargo.lock in the repository, nothing to audit"
    return 1
  fi
  current=$(advisories . "${files[@]}")

  base=${BASE_SHA:-}
  if [[ -z $base && -n ${BASE_REF:-} ]]; then
    # A checkout with full history already has it (and may have no credentials left to fetch).
    if ! base=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then
      git fetch --no-tags --depth=1 origin "$BASE_REF"
      base=$(git rev-parse FETCH_HEAD)
    fi
  fi

  if [[ -z $base ]]; then
    if [[ -z $current ]]; then
      echo "cargo audit: no advisories at or above $level." >>"$summary"
      return 0
    fi
    {
      echo "### cargo audit: $(count "$current") advisories at or above $level"
      echo
      table <<<"$current"
    } >>"$summary"
    echo "::error::cargo audit found advisories at or above $level, see the job summary"
    return 1
  fi

  git cat-file -e "$base^{commit}" 2>/dev/null || git fetch --no-tags --depth=1 origin "$base"
  base_list=""
  mapfile -t base_files < <(lockfiles "$base")
  if [[ ${#base_files[@]} -gt 0 ]]; then
    base_dir=$(mktemp -d)
    git archive "$base" -- "${base_files[@]}" | tar -x -C "$base_dir"
    base_list=$(advisories "$base_dir" "${base_files[@]}")
  fi

  new=$(comm -23 <(printf '%s\n' "$current" | sed '/^$/d') <(printf '%s\n' "$base_list" | sed '/^$/d'))
  if [[ -z $new ]]; then
    {
      echo "cargo audit: no new advisories at or above $level."
      if [[ -n $current ]]; then
        echo
        echo "<details><summary>$(count "$current") advisories already on the base branch</summary>"
        echo
        table <<<"$current"
        echo
        echo "</details>"
      fi
    } >>"$summary"
    return 0
  fi
  {
    echo "### cargo audit: $(count "$new") new advisories at or above $level"
    echo
    table <<<"$new"
  } >>"$summary"
  echo "::error::This change adds advisories at or above $level, see the job summary"
  return 1
}

case ${1:-} in
  gate) gate ;;
  *)
    echo "usage: $0 gate" >&2
    exit 64
    ;;
esac
