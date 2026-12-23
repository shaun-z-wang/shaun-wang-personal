---
name: disk-clean
description: Find and reclaim disk space on a dev host that uses git worktrees (graft) and bazel. Use when the user reports a full disk, ENOSPC, high df, "what is taking space", or wants to clean worktrees, bazel output bases, shared build caches, or git object bloat in a monorepo. Complements bento-cleanup, which only prunes small age-based caches.
---

# Disk Clean

Reclaims space on a Linux dev host (built and tested on a Bento Remote) where a large monorepo is checked out with many git worktrees and built with bazel. On the host it was written for, ~785G came back (91% to 38%) from three things that age-based cleanup never touches: merged-PR worktrees with their bazel output bases, an unbounded shared bazel disk cache, and git object bloat.

Sizes below are examples observed on one host, not expectations.

## Workflow (always)

1. **Measure.** Run `scripts/inventory.sh [main-repo-path]`. It is read-only and prints disk usage, every worktree with last-commit date, PR state and size, every bazel output base (active or orphan), shared caches, `.git` size, and sorbet caches. It takes a few minutes on big hosts.
2. **Present one table** of every deletion candidate with its size and the total reclaim, grouped by the sections below.
3. **Ask for approval and wait.** Do not delete anything, including the "safe" items, until the user approves. Let them veto individual rows.
4. **Execute only the approved rows**, then re-run `df -h` and report `Before / After / Reclaimed`.

Skip big `du` sweeps over `$HOME` or `/` outside the script. They walk the whole disk and take minutes. Size specific paths on demand.

## Do not touch

- The swap or hibernation file (often 60G+ at the filesystem root; it inflates `df` but is not reclaimable).
- The main repo's working tree and any active worktree.
- Bazel output bases whose workspace still exists, and the shared `cache` and `install` dirs under the bazel output user root.
- Interpreter versions (rbenv, pyenv) without per-version confirmation.

## 1. Worktrees with merged PRs

Source of truth is `git -C <repo> worktree list --porcelain`, which also finds nested worktrees that a directory glob misses. The inventory script does this. For each branch it asks GitHub for the PR state.

- **MERGED**: candidate for removal.
- **CLOSED, unmerged**: report only. There may be salvageable work.
- **OPEN or no PR**: keep.
- **DIR MISSING**: stale worktree metadata, nothing to reclaim. `git worktree prune` clears it.

Remove with `graft rm -f <name> ...` if graft is installed (it also removes the worktree's bazel output base), otherwise `git -C <repo> worktree remove -f <path>`. Batch 3 to 4 names per call; very long loops can trip permission classifiers.

Gotchas:
- Read the branch name from inside the worktree (`git branch --show-current`); never derive it from the directory name.
- On a shallow clone, avoid `graft sync`: it can stall on a full fetch and rebase failures, costing 10+ minutes for no removals. The PR-state check is more reliable anyway.
- If `graft rm` says "worktree not found", use `git -C <repo> worktree remove -f -f <path>` then `git worktree prune`.
- If a directory under the worktree root is not a git repo, it is a husk; confirm before `rm -rf`.

## 2. Bazel output bases

Bazel creates one hash dir per workspace under `${XDG_CACHE_HOME:-~/.cache}/bazel/_bazel_$USER/` and never garbage collects them. Each is 3-15G+. A worktree removed with plain `git worktree remove` leaves its base behind. `DO_NOT_BUILD_HERE` inside each dir names the workspace path.

- **Orphan** (workspace path gone, or marker missing after a partial delete): safe to delete. Typical sources are removed worktrees and temp dirs from agent jobs.
- **Stale** (worktree exists but is months old): optional, and only with the user's approval. The next build there is a cold rebuild. Match paths carefully, since nested worktrees and `bazel-*` companion dirs defeat flat patterns, and many stale worktrees never ran bazel.

```bash
d=<hash-dir>; chmod -R u+w "$d" && rm -rf "$d"
```

`chmod -R u+w` is required: bazel makes outputs read-only and `rm -rf` fails otherwise. Run the orphan sweep twice; the first pass can remove the marker file before finishing. In zsh, do not name a loop variable `status`.

## 3. Shared caches that grow without bound

These are not tied to any worktree, so removing worktrees never reclaims them. They only grow. Check them first when `df` is high.

| Path | Observed | Notes |
|---|---|---|
| `~/.cache/graft/bazel` | 399G | Shared bazel `--disk_cache` set by `~/.config/graft/bazelrc` for every worktree. Content-addressed and deduped, so no per-worktree slice. ~15 new worktrees in 2 weeks added ~300G. |
| `~/.cache/go-build` | 22G | `go clean -cache` |
| `~/go/pkg/mod` | 42G | `go clean -modcache`; refetched on next build |
| `~/.cache/uv`, `~/.cache/pip` | few G | refetch on demand |
| other tool caches (IDE agent data, tool-manager caches) | 20G each seen | verify what a dir is before deleting; keep downloaded tool binaries that re-download slowly |

Cost of clearing: the next bazel/go build is cold (10-30+ minutes for a large monorepo per worktree), and the shared bazel cache refills as you work. Correctness is unaffected; it is derived state.

## 4. Merged branches and git object bloat

`graft rm` and `git worktree remove` leave the local branches, and their objects keep the repo's `.git` large (37G to 59G in 2 weeks of churn on the reference host). After the worktrees go:

```bash
git -C <repo> worktree prune
git -C <repo> branch -D <merged-branch> ...      # only branches whose PR is MERGED
git -C <repo> gc --prune=now
```

Reference result: 28 merged branches deleted plus `gc --prune=now` took `.git` from 58G to 32G in about 10 minutes. `--prune=now` skips the two-week reflog grace window, which is fine for branches merged on GitHub but means recently orphaned commits are unrecoverable. Always confirm first.

## 5. Optional, ask per item

- Old interpreter versions (`rbenv versions`; keep the one in the repo's `.ruby-version`).
- Package-manager caches (pnpm, yarn): few G each, refetch on demand.
- Sorbet caches (`sorbet/.cache`): safe, regenerate on the next `srb` run, but slow.
- App logs and tmp dirs inside the repo (`log/`, `tmp/`): usually safe to truncate.
- Docker: `docker system prune -a` only with consent.
- Last resort: `bento remote resize-volume <GB>` then `bento remote reboot` (cannot shrink back).

## Permissions

Agent permission classifiers may deny recursive deletes, `git branch -D`, `git gc`, and `graft rm -f`. If a command is denied, do not retry it in smaller pieces or through another tool. Show the user the exact command and target and let them approve or run it.

## Adapting to your team

Everything here is parameterised by the main repo path and the GitHub repo (`gh repo view` supplies it). Paths in section 3 are examples; add your own with `DISK_CLEAN_EXTRA="path1 path2"` when running the script. For help with Bento disk issues, see #eng-bento-disk-space.
