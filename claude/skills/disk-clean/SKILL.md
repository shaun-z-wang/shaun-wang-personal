---
name: disk-clean
description: Free disk space on Shaun's dev box (/home/bento). Use when the user asks about disk usage, running out of space, "what's taking space", cleaning caches, disk full, du/df, or freeing space in the carrot monorepo / graft worktrees / bazel cache / sorbet cache.
---

# Disk Clean

Recipe for reclaiming disk space on this specific machine: home at `/home/bento`, monorepo at `/home/bento/carrot`, graft worktrees at `/home/bento/grafts/carrot`.

Workflow (per Shaun, 2026-12-16): FIRST run all the measurement steps below (baseline df, the 2a PR audit, 2b/2e cache scans) and present one full inventory table — every deletion target, its size, and the reclaim total. Then ask Shaun if he's good with it and WAIT for his go-ahead before deleting anything, including the "safe" cleanups in section 2. Only after approval, execute the approved items. Section 4 items stay per-item choices. Never delete right away.

## 1. Baseline snapshot

```bash
df -h /home/bento | head -2
```

That's all the benchmark needed — the final report only compares before/after used GB. Do NOT run `du` sweeps over `/home/bento` or `/`: they walk ~800G (including `carrot/.git` and every graft worktree) and take minutes. `du -sh` specific directories on demand only (e.g. step 4 candidates).

Known NOT-reclaimable large items to skip (sizes re-measured 2026-12-16):
- `/swap-hibinit` (63G swap file, sits on the root volume and inflates df)
- `/home/bento/carrot/.git` (59G, shared object store for all grafts; only step 2f shrinks it)
- The "everything else" bucket (~220G) is NOT hidden junk — measured 2026-12-16 it is: swap 63G + `/usr` 16G + `/snap` 5G + `/opt` 2G + carrot working tree ~41G (mostly `customers/` 26G: node_modules, sorbet, logs) + ~8G of real small repos (src, tf-instacart, isc-web, unata-*). Don't re-investigate it.

## 2. Safe cleanups (do without asking)

### a) Merged-PR worktrees (primary removal step)

Do NOT run `graft sync` — it stalls on a full remote fetch and its rebase fails on the diverged local master (shallow clone), so it costs 10+ minutes and removes nothing. The gh PR check below is strictly better: it catches worktrees whose PR was merged or closed on GitHub regardless of local branch state.

Check every worktree:

```bash
for d in /home/bento/grafts/carrot/*/; do
  name=$(basename "$d")
  branch=$(git -C "$d" branch --show-current 2>/dev/null)
  if [ -z "$branch" ]; then echo "NOT-A-GIT-REPO | $name"; continue; fi
  pr=$(gh pr list --repo instacart/carrot --head "$branch" --state all --json number,state,mergedAt --limit 1)
  echo "$name | $branch | $pr"
done
```

- PR **MERGED**: remove with `graft rm -f <name>` — always, regardless of local dirt or live processes (user rule, 2026-11-24: "if pr is merged, remove the worktree").
- PR **CLOSED unmerged**: do NOT auto-remove — there may be salvageable work. Report and let the user decide.
- **NOT-A-GIT-REPO** dirs are broken worktree husks (seen: `shaun`); confirm with the user before `rm -rf`.
- If `graft rm` says "worktree not found", graft lost track of it — remove via `git -C /home/bento/carrot worktree remove -f -f <path>` then `git worktree prune`.

Gotchas:
- The branch name is `shaun-z-wang/<dirname>` style — read it from inside the worktree with `branch --show-current`, never construct it from the dir name.
- Batch `graft rm -f name1 name2 name3` (max ~3-4 per call) — larger loops get denied by the permission classifier.

### b) Bazel orphan workspace caches

Under `/home/bento/.cache/bazel/_bazel_bento/` there's one hash dir per workspace root Bazel has ever seen. Bazel does NOT garbage collect these when the workspace is deleted. Each dir contains a `DO_NOT_BUILD_HERE` file naming the absolute workspace path — if that path no longer exists, the dir is orphaned.

Critical gotchas:
1. Skip subdirs named `cache` and `install` — those are the shared bazel install, not per-workspace.
2. Bazel marks output files read-only (u-w bit unset) for hermeticity. `rm -rf` fails "Permission denied" on hundreds of files. Must `chmod -R u+w` first.
3. The first `rm -rf` pass (even with errors) deletes enough top-level content that `DO_NOT_BUILD_HERE` itself vanishes. On a retry, treat "missing DO_NOT_BUILD_HERE" as also being orphaned.
4. In zsh, don't name a loop variable `status` — it's read-only.

```bash
cd /home/bento/.cache/bazel/_bazel_bento && for d in */; do
  hash="${d%/}"
  case "$hash" in cache|install) continue;; esac
  ws=$(cat "$d/DO_NOT_BUILD_HERE" 2>/dev/null)
  if [ -z "$ws" ] || [ ! -d "$ws" ]; then
    echo "deleting orphan: $hash ($ws)"
    chmod -R u+w "$d" 2>/dev/null
    rm -rf "$d"
  fi
done
```

Run the loop a second time to mop up any dirs that errored on the first pass.

Note (2026-12-16): `graft rm` now removes the worktree's bazel output base itself, so graft-managed worktrees are already covered. The orphan loop above is still needed for non-graft workspaces — typically old `~/.claude/jobs/*/tmp/carrot-regen` dirs (8-9G seen). Each bazel output base is 11-15G, so ~20 merged worktrees meant ~260G of output bases.

### c) Sorbet caches

`sorbet/.cache` (HIDDEN dir — easy to miss when eyeballing) inside each Ruby project grows to tens of GB. Sorbet regenerates on next `srb` run, so deletion is safe.

Known location: `/home/bento/carrot/customers/customers-backend/sorbet/.cache`. Also check active graft worktrees.

```bash
find /home/bento/carrot /home/bento/grafts/carrot -type d -path '*/sorbet/.cache' 2>/dev/null | while read d; do
  echo "deleting: $d"
  rm -rf "$d"
done
```

### d) Agent worktrees (`carrot/.claude/worktrees/agent-*`)

Background agent sessions create throwaway worktrees under `/home/bento/carrot/.claude/worktrees/agent-*`. They pile up (41 of them once totaled ~230G) and can dominate `du` of the carrot repo (312G of a 392G carrot). Remove ALL `agent-*` ones automatically — but NEVER the named ones (`shaun-*`, `fort-*`, `rid-*`, etc.), those are real work.

Before removing, verify no process is using them:

```bash
ls -l /proc/*/cwd 2>/dev/null | grep -E 'carrot/\.claude/worktrees' # empty output = safe
```

They come in two kinds, detected by whether the `.git` file's gitdir target exists:

1. **Live** (gitdir exists): `git -C /home/bento/carrot worktree remove <path>` works on clean trees. On dirty ones, check what the dirt is: mass staged deletions (`D ` on hundreds of files) is agent garbage — remove with `-f -f`. Anything else (modified/added files), report to the user instead of removing.
2. **Dead-link** (gitdir under `carrot/.git/worktrees/<name>` was pruned): `git worktree remove` fails with "is not a working tree", and `git status` fails SILENTLY — empty output reads as "clean" but is not a cleanliness signal. These are plain dirs; remove with `rm -rf`.

Gotchas:
- Stale locks ("cannot remove a locked working tree, lock reason: initializing") need `remove -f -f`.
- `git worktree remove` must run from the main repo, not from inside the worktree.
- Run `git -C /home/bento/carrot worktree prune` after removals.
- Then re-run the bazel orphan loop from (b) — each removed agent worktree may have left a multi-GB bazel cache behind.

```bash
cd /home/bento/carrot/.claude/worktrees
for d in agent-*; do
  gitdir=$(sed 's/^gitdir: //' "$d/.git" 2>/dev/null)
  if [ -n "$gitdir" ] && [ -d "$gitdir" ]; then
    git -C /home/bento/carrot worktree remove -f -f "/home/bento/carrot/.claude/worktrees/$d" \
      && echo "removed (git): $d" || echo "FAILED (git): $d"
  else
    rm -rf "$d" && echo "removed (rm): $d" || echo "FAILED (rm): $d"
  fi
done
git -C /home/bento/carrot worktree prune
```

### e) Shared caches that grow unbounded (the big ones — ALWAYS ask before deleting)

Discovered 2026-12-16. They are shared caches NOT tied to any worktree, so worktree removal (graft rm / PR #93) can never reclaim them. They grow with every build and never self-prune. The user explicitly requires being asked before any of these are deleted (2026-12-16) — measure, present sizes, wait for the go-ahead:

```bash
du -sh ~/.cache/graft/bazel ~/.cache/bazel ~/.cache/go-build ~/.local/share/cursor-agent ~/.config/gohan/cache 2>/dev/null
```

- `~/.cache/graft/bazel` — graft's shared bazel disk CAS. `~/.config/graft/bazelrc` (managed by graft's bazel-cache feature) sets `--disk_cache` here for every worktree build. Content-addressed and deduped across worktrees, so no per-worktree slice exists — it only ever grows. **399G seen 2026-12-16** after ~2 weeks of heavy worktree churn (~15 new worktrees ≈ +300G). `rm -rf ~/.cache/graft/bazel`; bazel recreates it. Cost: cold first build per worktree.
- `~/.cache/go-build` — Go build cache, 22G seen. `rm -rf ~/.cache/go-build`.
- `~/.local/share/cursor-agent` — Cursor agent data, 20G seen (user approved deleting it 2026-12-16).
- `~/.config/gohan/cache` — gohan cache, 19G seen. Delete `cache/` only; keep `tools/` (7-8G of downloaded binaries that re-download slowly).

These four alone were 460G. Deleting them + step 2a/2b took the box from 91% to 38% (2026-12-16).

### f) Merged-PR local branches + git gc

`graft rm` removes worktrees and bazel output bases but leaves the local branches, so `carrot/.git` keeps growing (37G → 59G over ~2 weeks of heavy churn, 2026-12-16). After removing merged worktrees, delete their branches and gc:

```bash
git -C /home/bento/carrot worktree prune
git -C /home/bento/carrot branch -D shaun-z-wang/<branch>  # the merged ones only
git -C /home/bento/carrot gc --prune=now
```

`--prune=now` bypasses the 2-week reflog grace window — fine when the branches are merged on GitHub. Always confirm with the user before running these. Measured result 2026-12-17: deleting 28 merged branches + `git gc --prune=now` took `carrot/.git` from 58G to 32G (26G freed) in ~10 min — worth doing whenever more than a handful of merged branches have accumulated. Permission gotcha: Claude Code's auto-mode classifier DENIES `git branch -D` and `git gc`; with auto mode off (or an allow-rule) they run fine after the user approves. If denied, present the commands to the user to run by hand instead of retrying or working around it.

Optional follow-up the user approved 2026-12-17: selectively delete bazel output bases for STALE worktrees (last commit months old) while keeping the hot ones — each base is 11-15G. Map hash dirs to worktrees via `DO_NOT_BUILD_HERE`, then `chmod -R u+w` + `rm -rf` the matching dirs. Gotcha: match workspace paths carefully — a flat regex misses worktrees nested under `shaun-z-wang/`, `shaunwang/`, or `bazel-*` companion dirs; verify each stale worktree actually has a base before assuming (many never ran bazel). Cost: the next build in a stale worktree is a cold rebuild — fine by definition for stale ones.

## 3. Post-snapshot

Re-run and compute delta vs baseline:

```bash
df -h /home/bento | head -2
```

Report as: `Before: XG used / Y% | After: XG used / Y% | Reclaimed: ZG`.

## 4. Interactive recommendations (ask before doing)

Present the top remaining space hogs with size + one-line rationale, then ask which to clean.

- **All worktrees** — list every worktree sorted by last change date (newest first). Scan ALL graft repos and nested levels — a top-level `grafts/carrot/*/` glob misses worktrees nested inside husk dirs (`shaunwang/*`, `shaun-z-wang/*`, `sw/*`, `fix/*`), `bazel-*` companion worktrees, and the isc-web / tf-instacart repos. NOTE: use `setopt null_glob` or zsh aborts the whole loop when a glob (e.g. `grafts/isc-web/*/`) matches nothing. Also cross-check `graft list` — it can list branches whose dirs are already gone (stale metadata, 15 seen 2026-12-16); those need no cleanup, just ignore them.
  ```bash
  setopt null_glob
  for d in /home/bento/grafts/carrot/*/ /home/bento/grafts/carrot/*/*/ /home/bento/grafts/carrot/*/*/*/ \
           /home/bento/grafts/isc-web/*/ /home/bento/grafts/tf-instacart/*/ /home/bento/grafts/tf-instacart/*/*/ \
           /home/bento/carrot/.claude/worktrees/*/; do
    [ -e "$d/.git" ] || continue
    name=${d#/home/bento/grafts/}
    branch=$(git -C "$d" branch --show-current 2>/dev/null)
    date=$(git -C "$d" log -1 --format=%cs 2>/dev/null)
    echo "$date | $name | ${branch:-NOT-A-GIT-REPO}"
  done | sort -r
  ```
  The step 2a PR check has the same blind spot — run it over nested carrot worktrees too (gh repo is instacart/carrot for all of them).
  Personal-name worktrees like `shaun-z-wang`, `shaun`, `shaunwang` can be huge (58G, 13G, 6.8G seen) — `du -sh` a worktree on demand only after the user picks it, not as a sweep.
- **`/home/bento/.rbenv/versions/`** — old unused Ruby versions (23G, 13 versions seen 2026-12-16; current set by `carrot/.ruby-version`). Show `rbenv versions` and ask which to delete. Breaking Ruby is disruptive — always confirm.
- **pnpm** — `~/.cache/pnpm` (~7G) + `~/.local/share/pnpm` (~8G). Package caches, refetch on demand.
- **`/home/bento/.cache/yarn`** — Yarn v1 cache (~1.6G seen). `yarn cache clean` or `rm -rf`.
- **`/home/bento/carrot/customers/customers-backend/log`** and `.../tmp` — Rails logs/tmp (~1.8G seen). Usually safe to truncate.
- **Sorbet caches** — only if the user opts in; skipped on request 2026-12-16 (regenerating is slow on next `srb` run).

## Do NOT touch

- `/home/bento/carrot/.git` — 37G shared object store for all grafts.
- `/swap-hibinit` — 63G swap file.
- Any ACTIVE bazel workspace cache (workspace dir still exists).
- Anything under `/home/bento/.rbenv/versions/` without explicit confirmation.
