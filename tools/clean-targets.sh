#!/bin/bash
# Frees the disk that build output takes in this repo's idle worktrees.
#
#   tools/clean-targets.sh [days]            lists what it would delete
#   tools/clean-targets.sh [days] --delete   deletes it
#
# Only Cargo's and Xcode's own folders under target/ go; screenshots, recordings and anything else kept
# there stay, and so does the worktree. A worktree is idle when no process is working in it and no
# build has written to it for `days`, 2 unless given. kache brings the crates back at the next build.
# The sizes are at most what comes free: files kache cloned into target/ share their blocks with its store.
set -euo pipefail
cd "$(dirname "$0")/.."
days=2
delete=
for arg in "$@"; do
  case "$arg" in
    --delete) delete=1 ;;
    *[!0-9]* | '') echo "usage: tools/clean-targets.sh [days] [--delete]" >&2; exit 2 ;;
    *) days=$arg ;;
  esac
done

here=$(git rev-parse --show-toplevel)
# Every running process's working folder and command, to leave a worktree in use alone.
busy=$({ lsof -w -a -d cwd -Fn 2>/dev/null || true; ps -axww -o command=; })
idle=()
while read -r tree; do
  [ "$tree" != "$here" ] && [ -d "$tree/target" ] && [ ! -L "$tree/target" ] || continue
  if grep -qF "$tree" <<<"$busy"; then
    echo "in use  $tree"
    continue
  fi
  for name in debug release ci clippy apple apple-install aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim; do
    folder="$tree/target/$name"
    [ -d "$folder" ] && [ ! -L "$folder" ] || continue
    # Cargo and Xcode both write within three levels of the top at every build.
    [ -z "$(find "$folder" -maxdepth 3 -mtime "-$days" -print -quit)" ] || continue
    [ -z "$(git -C "$tree" ls-files "target/$name" | head -1)" ] || continue
    idle+=("$folder")
  done
done < <(git worktree list --porcelain | sed -n 's/^worktree //p')

[ ${#idle[@]} -gt 0 ] || { echo "nothing idle for $days days"; exit 0; }
printf '%s\0' "${idle[@]}" | xargs -0 -n 1 -P 4 du -sk | sort -rn |
  awk -F'\t' '{ total += $1; printf "%6.1f GB  %s\n", $1 / 1048576, $2 } END { printf "%6.1f GB  in all\n", total / 1048576 }'
if [ -z "$delete" ]; then
  echo "Nothing was deleted. Add --delete to delete these."
  exit 0
fi
rm -rf "${idle[@]}"
echo "deleted"
