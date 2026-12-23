#!/usr/bin/env bash
# Bring a fresh workshop clone to a runnable state: clone each pinned M0
# repository into the workshop at its pinned commit, check any that already
# exist, then let tools/sync.sh do the rest.
# Reads public repositories only; needs no credentials.
# --toolchain also clones the pinned compiler and runtime sources.
set -euo pipefail
cd "$(dirname "$0")"
root=$(pwd -P)
org=https://github.com/project-silica
pins=bootstrap.pins
die() { echo "ERROR: bootstrap: $*"; exit 1; }
case "$#:${1:-}" in
  0:|1:--toolchain) ;;
  *) die "usage: bootstrap.sh [--toolchain]" ;;
esac

# Resolve every core revision before cloning or executing anything from os.
# A missing or malformed line cannot turn an existing checkout into a default.
repos=(idl kernel os system .github)
declare -A revisions
for repo in "${repos[@]}"; do
  revisions[$repo]=$(awk -v r="$repo" '
    $1 == r { count++; if (NF == 2 && $2 ~ /^[0-9a-f]{40}$/) pin = $2 }
    END { if (count != 1 || !length(pin)) exit 1; print pin }
  ' "$pins") || die "need exactly one valid $repo revision in $pins"
done

for repo in "${repos[@]}"; do
  pin=${revisions[$repo]}
  if [ -e "$repo" ] || [ -L "$repo" ]; then
    top=$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null || true)
    [ "$top" = "$root/$repo" ] || die "$repo exists but is not its own Git repository"
    git -C "$repo" merge-base --is-ancestor "$pin" HEAD 2>/dev/null ||
      die "$repo HEAD does not contain pinned commit $pin"
    continue
  fi
  # Only publish a complete checkout. Never replace a concurrent clone.
  mkdir -p target
  stage=$(mktemp -d "$root/target/bootstrap-$repo.XXXXXX") || die "cannot stage $repo"
  trap 'rm -rf "${stage:?}"' EXIT
  git clone --quiet --no-checkout "$org/$repo.git" "$stage" || die "cannot clone $repo"
  [ "$(git -C "$stage" cat-file -t "$pin" 2>/dev/null)" = commit ] || die "$repo has no commit $pin"
  git -C "$stage" checkout --quiet -B main "$pin" || die "cannot check out $repo at $pin"
  mv -nT "$stage" "$repo" && [ ! -e "$stage" ] || die "cannot publish $repo"
  trap - EXIT
done

[ -x tools/sync.sh ] || die "missing tools/sync.sh"
./tools/sync.sh "$@"
[ -f spec/SPEC.md ] || die "spec/SPEC.md missing; this is not a complete workshop checkout"
echo "BOOTSTRAP: OK"
