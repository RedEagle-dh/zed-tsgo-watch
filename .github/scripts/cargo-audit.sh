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
#   cargo-audit.sh fix    Run `cargo update --package <crate>` for every vulnerable crate on
#                         FIX_BRANCH (reset to the default branch), push it, open or update its
#                         PR and start CI_WORKFLOWS on it.
#
# Environment:
#   AUDIT_LEVEL     low | medium | high | critical (default: high), from the advisory's CVSS
#                   score. Advisories without a CVSS score count at every level.
#   AUDIT_IGNORE    space-separated advisory IDs to ignore, e.g. "RUSTSEC-2024-0001", in
#                   addition to the IDs in .github/audit-ignore (one per line, # comments)
#   BASE_SHA        gate: commit to compare with
#   BASE_REF        gate: branch to compare with when BASE_SHA is empty
#   DEFAULT_BRANCH  fix: base branch of the PR
#   FIX_BRANCH      fix: branch for the fix (default: audit/cargo-audit-fix)
#   CI_WORKFLOWS    fix: workflow files to start on FIX_BRANCH. Pushes made with
#                   GITHUB_TOKEN don't trigger workflows, so the job starts them itself.
#   GH_TOKEN        fix: token for gh (contents, pull-requests and actions: write)
set -euo pipefail
export LC_ALL=C

level=${AUDIT_LEVEL:-high}
summary=${GITHUB_STEP_SUMMARY:-/dev/stderr}
# Yanked crates are only warnings; skipping the check saves a crates.io index lookup.
audit_args=(--no-yanked --color never)
# Advisories without a fix yet. The file is the place for them: CI and the daily job both read it.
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

# name@version of every crate with a vulnerability at or above $level in the lockfile $1.
vulnerable_crates() {
  local json
  json=$(report "$1") || return
  jq -r --arg level "$level" "$rank"'
    .vulnerabilities.list[]
    | select((.severity | rank) >= ($level | rank))
    | "\(.package.name)@\(.package.version)"' <<<"$json" | sort -u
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

fix() {
  : "${DEFAULT_BRANCH:?DEFAULT_BRANCH is required}" "${GH_TOKEN:?GH_TOKEN is required}"
  local branch=${FIX_BRANCH:-audit/cargo-audit-fix}
  local before after fixed authors pr body remote="" file crate crates manifest
  local -a files
  local bot_name="github-actions[bot]"
  local bot_email="41898282+github-actions[bot]@users.noreply.github.com"

  mapfile -t files < <(lockfiles)
  if [[ ${#files[@]} -eq 0 ]]; then
    echo "::error::No Cargo.lock in the repository, nothing to audit"
    return 1
  fi
  before=$(advisories . "${files[@]}")
  if [[ -z $before ]]; then
    echo "cargo audit: no advisories at or above $level on $DEFAULT_BRANCH." >>"$summary"
    return 0
  fi

  # Leave the branch alone once someone else (the AI fix or a person) committed to it.
  if git ls-remote --exit-code --heads origin "$branch" >/dev/null; then
    git fetch --no-tags origin "$DEFAULT_BRANCH" "$branch"
    remote="refs/remotes/origin/$branch"
    authors=$(git log --format='%an' "origin/$DEFAULT_BRANCH..$remote" | sort -u)
    if [[ -n $authors && $authors != "$bot_name" ]]; then
      echo "::warning::$branch has commits by other authors ($(tr '\n' ' ' <<<"$authors")); leaving it as it is"
      echo "cargo audit: $branch has commits by other authors, not overwritten. Merge or close its PR first." >>"$summary"
      return 0
    fi
  fi

  git switch -C "$branch"
  for file in "${files[@]}"; do
    manifest=$(dirname "$file")/Cargo.toml
    crates=$(vulnerable_crates "$file")
    for crate in $crates; do
      # Semver-compatible only: the newest version that the requirements in Cargo.toml allow.
      cargo update --manifest-path "$manifest" --package "$crate" ||
        echo "::warning::cargo update could not update $crate in $file"
    done
  done

  after=$(advisories . "${files[@]}")
  fixed=$(comm -23 <(printf '%s\n' "$before") <(printf '%s\n' "$after" | sed '/^$/d'))

  if [[ -z $fixed ]]; then
    git checkout --quiet -- .
    {
      echo "### cargo audit: nothing to fix within the version requirements in Cargo.toml"
      echo
      table <<<"$before"
      echo
      echo "Solutions and dependency paths (\`cargo audit\`):"
      echo
      echo '```'
      while IFS= read -r file; do
        cargo audit --no-fetch --file "$file" "${audit_args[@]}" 2>&1 || true
      done < <(cut -f1 <<<"$before" | sort -u)
      echo '```'
    } >>"$summary"
    echo "::error::cargo audit found advisories that cargo update can't fix within the version requirements, see the job summary"
    return 1
  fi

  # Only lockfiles; hooks off, since nothing from the repository should run here.
  git add -u -- ':(glob)**/Cargo.lock'
  git -c core.hooksPath=/dev/null -c user.name="$bot_name" -c user.email="$bot_email" commit --quiet \
    -m "fix(deps): update vulnerable crates" \
    -m "Fixes $(count "$fixed") advisories at or above $level (cargo audit)."

  if [[ -n $remote ]] &&
    [[ $(git rev-parse "HEAD^{tree}") == $(git rev-parse "$remote^{tree}") ]] &&
    git merge-base --is-ancestor "origin/$DEFAULT_BRANCH" "$remote"; then
    echo "cargo audit: $branch is already up to date." >>"$summary"
    return 0
  fi
  git push --force origin "$branch"

  body=$(mktemp)
  {
    echo "\`cargo update\` raised vulnerable crates to the newest version that the requirements in Cargo.toml allow."
    echo
    echo "### Fixed ($(count "$fixed"))"
    echo
    table <<<"$fixed"
    if [[ -n $after ]]; then
      echo
      echo "### Still open ($(count "$after")), needs a change to the version requirements"
      echo
      table <<<"$after"
    fi
    echo
    echo "Opened by the daily audit workflow. If CI fails, the AI fix workflow tries to repair the branch. Merge this PR yourself after review."
  } >"$body"

  pr=$(gh pr list --head "$branch" --base "$DEFAULT_BRANCH" --state open --json number --jq '.[0].number // empty')
  if [[ -n $pr ]]; then
    gh pr edit "$pr" --body-file "$body"
  else
    gh pr create --head "$branch" --base "$DEFAULT_BRANCH" \
      --title "fix(deps): fix vulnerable dependencies (cargo audit)" --body-file "$body"
  fi

  for workflow in ${CI_WORKFLOWS:-}; do
    gh workflow run "$workflow" --ref "$branch"
  done
  {
    echo "### cargo audit fix: $(count "$fixed") advisories fixed on \`$branch\`"
    echo
    table <<<"$fixed"
  } >>"$summary"
}

case ${1:-} in
  gate) gate ;;
  fix) fix ;;
  *)
    echo "usage: $0 gate|fix" >&2
    exit 64
    ;;
esac
