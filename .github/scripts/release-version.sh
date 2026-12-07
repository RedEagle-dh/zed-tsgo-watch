#!/usr/bin/env bash
# The version of the extension and of the server, kept in one place for releases.
#
#   release-version.sh get          print the version, fail if the files disagree
#   release-version.sh set <x.y.z>  write the version into every file below
#
# Files: extension.toml (what Zed and the Nix package show), Cargo.toml, server/Cargo.toml and the
# entries of both crates in their Cargo.lock. The release tag is v<version>.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

manifests=(extension.toml Cargo.toml server/Cargo.toml)
# Lock file and the crate whose entry it holds
locks=("Cargo.lock tsgo-watch" "server/Cargo.lock tsgo-watch-lsp")

# The top-level `version = "…"` line. Each manifest has exactly one.
manifest_version() {
  local lines
  lines=$(grep -E '^version = "[^"]*"$' "$1" || true)
  if [ "$(printf '%s' "$lines" | grep -c .)" -ne 1 ]; then
    echo "$1: expected exactly one top-level version line" >&2
    return 1
  fi
  sed -E 's/^version = "(.*)"$/\1/' <<<"$lines"
}

lock_version() {
  awk -v name="$2" '
    $0 == "name = \"" name "\"" { found = 1; next }
    found { sub(/^version = "/, ""); sub(/"$/, ""); print; exit }
  ' "$1"
}

get() {
  local version="" file v lock
  for file in "${manifests[@]}"; do
    v=$(manifest_version "$file")
    if [ -z "$version" ]; then
      version=$v
    elif [ "$v" != "$version" ]; then
      echo "$file has version $v, ${manifests[0]} has $version" >&2
      return 1
    fi
  done
  for lock in "${locks[@]}"; do
    # shellcheck disable=SC2086
    v=$(lock_version $lock)
    if [ "$v" != "$version" ]; then
      echo "${lock%% *} has ${lock#* } ${v:-missing}, the manifests have $version" >&2
      return 1
    fi
  done
  echo "$version"
}

set_version() {
  local new=$1 file lock
  if ! [[ $new =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "not a version of the form x.y.z: $new" >&2
    return 1
  fi
  get >/dev/null
  for file in "${manifests[@]}"; do
    NEW=$new perl -pi -e 's/^version = "[^"]*"$/version = "$ENV{NEW}"/' "$file"
  done
  for lock in "${locks[@]}"; do
    NEW=$new NAME=${lock#* } perl -0pi -e \
      's/^name = "\Q$ENV{NAME}\E"\nversion = "[^"]*"$/name = "$ENV{NAME}"\nversion = "$ENV{NEW}"/m' \
      "${lock%% *}"
  done
  [ "$(get)" = "$new" ]
}

case ${1:-} in
  get) get ;;
  set) set_version "${2:?usage: $0 set <x.y.z>}" ;;
  *)
    echo "usage: $0 get | set <x.y.z>" >&2
    exit 2
    ;;
esac
