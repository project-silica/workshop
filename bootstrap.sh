#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root=$(pwd -P)
url=https://github.com/project-silica/devtools
usage="usage: bootstrap.sh [--toolchain] [--branch NAME] [--run TOOL...]"
die() { echo "ERROR: bootstrap: $*"; exit 2; }

branch=main
args=(sync)
while [ $# -gt 0 ]; do
  case "$1" in
    --toolchain) args+=(--group core --group toolchain) ;;
    --branch)
      [ $# -gt 1 ] || die "$usage"
      branch=${2:-main}
      args+=(--branch "$branch")
      shift ;;
    --run)
      shift
      [ $# -gt 0 ] || die "$usage"
      args=("$@")
      break ;;
    *) die "$usage" ;;
  esac
  shift
done

if [ ! -e devtools ]; then
  commit=$(awk '/^\[/ { here = $0 == "[repos.devtools]" } here && $1 == "commit" { gsub(/"/, "", $3); print $3 }' workspace.toml)
  name=main
  if [ "$branch" != main ]; then
    found=$(git ls-remote "$url" "refs/heads/$branch") || die "cannot ask devtools for its branch $branch"
    if [ -n "$found" ]; then
      commit=${found%%[[:space:]]*}
      name=$branch
    fi
  fi
  [[ $commit =~ ^[0-9a-f]{40}$ ]] || die "workspace.toml pins no devtools commit"
  mkdir -p target
  stage=$(mktemp -d "$root/target/bootstrap.XXXXXX")
  trap 'rm -rf "${stage:?}"' EXIT
  git clone --quiet --no-checkout "$url" "$stage"
  git -C "$stage" checkout --quiet -B "$name" "$commit"
  mv -nT "$stage" devtools
fi

export SILICA_WS=$root
(cd devtools && cargo build --quiet --release --locked --offline --target-dir target)
exec devtools/target/release/dev "${args[@]}"
