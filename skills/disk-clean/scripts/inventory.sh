#!/usr/bin/env bash
# Read-only disk inventory for dev hosts that use git worktrees (e.g. graft) and bazel.
# Deletes nothing. Usage: inventory.sh [path-to-main-repo]
#   DISK_CLEAN_EXTRA="path1 path2"  extra cache dirs to size
set -u

REPO="${1:-${DISK_CLEAN_REPO:-}}"
if [ -z "$REPO" ]; then
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || {
    echo "Not inside a git repo; pass the main repo path as the first argument." >&2
    exit 1
  }
  REPO=$(dirname "$common")
fi
GH_REPO=$(cd "$REPO" && gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
BAZEL_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/bazel/_bazel_${USER:-$(id -un)}"

echo "## Disk"
df -h "$HOME" | sed -n '1,2p'
echo

echo "## Worktrees of $REPO (PR state from ${GH_REPO:-<gh unavailable>})"
echo "last_commit | pr | size | branch | path"
git -C "$REPO" worktree list --porcelain | awk '
  /^worktree /{p=substr($0,10)}
  /^branch /{b=substr($0,8); sub("refs/heads/","",b); print p "\t" b}
  /^detached/{print p "\t(detached)"}' | tail -n +2 | while IFS=$'\t' read -r path branch; do
  [ -d "$path" ] || { echo "- | - | - | $branch | $path (DIR MISSING - stale metadata, git worktree prune)"; continue; }
  date=$(git -C "$path" log -1 --format=%cs 2>/dev/null || echo "-")
  pr="-"
  if [ -n "$GH_REPO" ] && [ "$branch" != "(detached)" ]; then
    pr=$(gh pr list --repo "$GH_REPO" --head "$branch" --state all --json number,state --limit 1 \
         -q '.[0] | "\(.state) #\(.number)"' 2>/dev/null)
    [ -z "$pr" ] && pr="NO-PR"
  fi
  size=$(du -sh "$path" 2>/dev/null | cut -f1)
  echo "$date | $pr | $size | $branch | $path"
done | sort -r
echo

echo "## Bazel output bases ($BAZEL_ROOT)"
if [ -d "$BAZEL_ROOT" ]; then
  for d in "$BAZEL_ROOT"/*/; do
    h=$(basename "$d")
    case "$h" in cache|install) echo "shared | $(du -sh "$d" 2>/dev/null | cut -f1) | $h"; continue;; esac
    ws=$(cat "$d/DO_NOT_BUILD_HERE" 2>/dev/null)
    if [ -z "$ws" ] || [ ! -d "$ws" ]; then st=ORPHAN; else st=active; fi
    echo "$st | $(du -sh "$d" 2>/dev/null | cut -f1) | $h | ${ws:-<marker missing>}"
  done | sort
else
  echo "(none)"
fi
echo

echo "## Shared caches and tool dirs (only existing paths)"
for p in \
  "$HOME/.cache/graft/bazel" "$HOME/.cache/bazel" "$HOME/.cache/go-build" "$HOME/go/pkg/mod" \
  "$HOME/.cache/uv" "$HOME/.cache/pnpm" "$HOME/.local/share/pnpm" "$HOME/.cache/yarn" \
  "$HOME/.cache/pip" "$HOME/.rbenv/versions" "$HOME/.local/share/cursor-agent" \
  "$HOME/.config/gohan/cache" $(echo "${DISK_CLEAN_EXTRA:-}"); do
  [ -e "$p" ] && du -sh "$p" 2>/dev/null
done | sort -rh
echo
echo "graft bazel disk cache config:"; cat "$HOME/.config/graft/bazelrc" 2>/dev/null || echo "(none)"
echo

echo "## Repo object store and sorbet caches"
du -sh "$REPO/.git" 2>/dev/null
echo "local branches: $(git -C "$REPO" branch --format='%(refname:short)' | wc -l)"
git -C "$REPO" worktree list --porcelain | awk '/^worktree /{print substr($0,10)}' | while read -r w; do
  find "$w" -maxdepth 5 -type d -path '*/sorbet/.cache' 2>/dev/null
done | while read -r d; do du -sh "$d"; done
