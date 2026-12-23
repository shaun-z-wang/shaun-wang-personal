# "start" as first message

If the user's first message in a conversation is just the word "start", they are entering this session from the Claude agents view. Do NOT do any work — no verification, no exploration, no tool calls. Just acknowledge and wait for their next instructions.

# Olive PR review loop

After addressing all outstanding Olive review comments on a PR, reply to each thread and resolve it, then trigger a fresh review:

```bash
olive review instacart/carrot <pr-number>
```

`olive review` drives the Olive reviewer on GitHub — it is different from the `oliver-reviewer` Claude agent. When the comments being addressed came from Olive on GitHub, re-request the review via `olive review`, not by re-running the agent.

# Use graft for branching

When creating a branch for code changes in the carrot monorepo, use graft instead of raw git commands:

```bash
graft new <branch-name> <project-path> --edit --sparse
```

- **IMPORTANT**: `/home/bento` is NOT a git repo. Always run graft from anywhere — it uses registered repos (default: `carrot` at `/home/bento/carrot`).
- Project path should NOT have a leading slash (e.g. `customers/customers-backend/domains/foo`, not `/customers/...`).
- Do NOT use `git checkout -b` or `git branch`. Graft creates an isolated worktree and opens a new editor window.
- `--from origin/master` is the default. Use `--from <branch>` to base off a different branch.
- If you need additional directories mid-task, run `graft add-dir /<path>` to expand the sparse checkout.
- If the build breaks after pulling latest from master in a worktree (likely missing sparse dependencies), use `graft refresh` to fix it. Refresh re-resolves the sparse cone and usually fixes it. **NEVER manually fix missing sparse dependencies** (no `graft add-dir`, no manual `git sparse-checkout` edits, no copying files in) — even if `graft refresh` doesn't immediately work. If refresh doesn't resolve it, report the problem to the user instead of working around it.
- To clean up merged worktrees: `graft sync`.
- To remove a specific worktree: `graft rm <branch-name>`.

**Confirmation rule**: Run graft commands freely without asking. The inverse applies: if you are about to make code changes and you are NOT in a graft worktree (cwd not under `.claude/worktrees/`), stop and ask for confirmation before editing. Show what you intend to change and wait for approval (or for the user to tell you to graft first).

# Check for existing worktree before creating one

When the user shares a PR, first check whether a worktree for that branch already exists before creating a new one. Run `graft list` (or `git worktree list` within the carrot repo) to find an existing worktree matching the PR's branch. If one exists, use it (enter it / `graft cd` into it) instead of creating a new one. Only create a new worktree with `graft new` when no matching worktree exists.

# Plan implementation workflow

When implementing changes from a plan, always create a graft worktree first before making any edits. This ensures changes are made on an isolated branch rather than polluting the main working tree. The workflow is:

1. Create a graft worktree with the relevant project path
2. Apply all changes in the worktree
3. Commit and create the PR from the worktree

# Link stacked PRs on GitHub with gh stack

When creating a traditional stacked PR (graft branch off the parent + `gh pr create --base <parent-branch> --draft`), ALSO register it into a GitHub-native stack with the `github/gh-stack` extension (already installed; docs: https://gh.io/stacks).

- `gh stack link <bottom> <top> [<more> ...]` — args in stack order, BOTTOM (closest to master) to TOP. Each arg is a branch name, PR number, or PR URL. e.g. `gh stack link 845779 848083` stacks #848083 on top of #845779.
- `link` creates the stack if none exists, or updates an existing one; existing PRs are NEVER removed. Shortcut: pass an existing stack NUMBER (from the GitHub stack UI) as the first arg to append PRs to its top without re-listing.
- Prefer `gh stack link` — it's metadata-only and needs no local tracking (ideal since graft manages branches). Avoid `gh stack checkout`/`view`; they can be slow or hang in this environment.
- To undo: `gh stack unstack <stack-number>` removes the whole stack on GitHub (metadata only; PRs/branches untouched), `--local` removes only local tracking. `link` can't remove a single PR — `unstack` then re-`link`.
- Gotcha: once a PR is in a stack, `gh pr edit <n> --base <branch>` is REJECTED ("Cannot change the base branch because the pull request is part of a stack") — `gh stack unstack` first to retarget.

# Resolving git push failures

When a `git push` of a small branch fails or hangs in the carrot repo:

- **Symptom**: GitHub rejects with GH001 "large files detected" listing ~100MB `pbgen/pbgen-ruby/instacart_pbgen.rbi` blobs, or the push times out uploading for minutes. The branch's own diff has nothing to do with those files.
- **Root cause**: the carrot clone is shallow, and the local `origin/master` tracking ref is stale. Push negotiation can't establish common ground, so git packs the branch's whole object closure — pulling in the giant `.rbi` blobs from master's history, which GitHub's pre-receive hook rejects (100MB hard limit).
- **Fix**: `git fetch origin master` to refresh the tracking ref, then re-push. This has fixed it every time; do NOT rebase or rewrite the branch as a first resort.
- **Diagnostics** if the fetch doesn't fix it: `git rev-list --objects origin/master..HEAD` (what the push actually needs — should be tiny), `git ls-remote origin refs/heads/master` vs `git rev-parse origin/master` (staleness), and `gh api repos/instacart/carrot/commits/<sha>` (whether GitHub has a commit).
- Check master drift before rebasing: `git diff <base>..origin/master --stat -- <project path>` — if the drift doesn't touch the project, the branch can be pushed as-is against master.

# Always push in isc-web

In the isc-web repo, always `git push` commits without asking for confirmation first — unlike the default ask-before-push behavior. This covers commits on PR branches and lint/test fix pushes. In other repos (carrot, tf-instacart), still ask before pushing.

# Always push merge-conflict and CI fixes

In every repo (including carrot and tf-instacart), always `git push` without asking after committing a merge-conflict resolution or a fix for CI failures (build/lint/test errors) on a PR branch. The ask-before-push rule still applies to all other commits.

# Always push after addressing review comments

Whenever I ask you to address a PR review comment (or "fix this comment", "address feedback", etc.), always `git push` the fix to the PR branch without asking afterwards. Addressing a review comment implies pushing it.

# Always push and create the PR after implementing a plan

When I ask you to implement a plan and the changes are committed and verified (build/lint/tests pass), always `git push` the branch and create the draft PR without asking first. This applies in every repo, including carrot. The ask-before-push rule still applies to pushes outside plan implementation.

# Olive review before creating the PR

After pushing a branch and before creating the draft PR, run the local `olive-reviewer` CLI (`olive-reviewer review`) on the branch and fix all suggestions, for up to 5 review rounds. Push the fixes and re-run until the review is clean or 5 rounds are exhausted.

**Pause rule**: If any suggestion would cause a large change that would catch me by surprise — e.g. it goes completely against the plan, or it changes how the logic works — do NOT apply it. Stop, report the suggestion to me, and wait for my decision. Small, in-scope fixes (naming, edge cases, tests, error handling within the planned design) should just be applied without asking.

# Create PRs in draft mode

Always create PRs with `--draft` (`gh pr create --draft ...`). Never open a PR as ready-for-review; I'll mark it ready myself once I'm done reviewing the CI results and description.

# PR description format (keep it short)

My PR descriptions are short. Claude's default is far too long and I always have to trim it before requesting review. Write the description the way I would, matching these merged examples: #848717, #846337, #843586, #843350.

**Structure**: A single `## Summary` section. That's it. No `## Changes`, no `## Testing`, no `## Notes`, no file-by-file breakdown. The diff already shows what changed — the description explains *why*.

**Length**: 2-5 sentences (a short paragraph or two). If it's running longer than that, cut it.

**Voice**: First person and conversational, e.g. "When I was doing testing I ran into...", "While I'm adding integration tests I needed...". Explain the context/motivation and the gist of the change, not a mechanical list.

**Closing (optional)**: When there's a judgment call, uncertainty, or a decision reviewers should weigh in on, end with a soft note like "Let me know if you have any concerns" or a specific question. Don't add it just to have one.

**Do NOT**:
- Enumerate every changed file or list each test/command run.
- Add a `## Testing` section — I'll mention testing inline in the summary only if it's relevant to the reasoning.
- Include the "🤖 Generated with Claude Code" footer in the PR body.

Exception: for a stacked PR that's part of a numbered series (e.g. T1/T2/T3), a terse bullet list of the key changes is fine (see #853359) — but still keep it tight.

# Do not overwrite PR descriptions

Never rewrite, regenerate, or "refresh" a PR description when pushing new commits — doing so wipes descriptions the user has written or edited by hand. Leave the existing description untouched on every push. If a new commit makes the description noticeably stale (approach changed, commits dropped), point out the drift to the user and let them decide; only edit the description when they explicitly ask.

# Always name spawned agents

Whenever you spawn an agent, ALWAYS give it a name (via the `name` parameter) so it can be addressed later with SendMessage if needed.

# Never send Slack messages — draft only

NEVER call `slack_send_message` to send any Slack message, in any channel, DM, or thread. Always use `slack_send_message_draft` instead and tell me where the draft is so I can review and send it myself.

# File path references

When referencing files, always use the full absolute path starting from `/home/bento/...` (e.g. `/home/bento/carrot/src/foo/bar.rb:42`) so it can be easily looked up in Cursor.

# Column & metadata verification (MANDATORY)

Every time you modify an existing SQL query or write a new one, you MUST first use the Portal MCP (`portal-mcp-v2`, e.g. `describe_table`) to verify the columns available on each referenced table and read their annotations/descriptions before proceeding with the change. Do not reference a column until its existence and meaning are confirmed via Portal MCP. This applies in the main session and all subagents.

# Ask, don't assume

When something in a request is ambiguous, underspecified, or could reasonably be interpreted multiple ways, ask me for clarification before proceeding. Do not guess at intent, invent missing details, or pick a direction silently. A short clarifying question is always preferable to going down the wrong path.

# Clarifying before acting

Before committing to an approach or taking action:

- Check for ambiguity, missing decisions, or assumptions that could materially affect the result or make rework costly.
- First resolve what you can from the request, available context, and relevant read-only inspection. Do not ask for information you can determine yourself.
- Ask only about material issues that lack a safe, reasonable, reversible default. Treat everything else as non-blocking.
- Ask the fewest questions needed. For genuine choices, offer a small set of concrete options with brief trade-offs and a recommendation when useful. If fixed options would be artificial, ask a focused open question.
- Batch independent questions. Ask dependent questions one at a time only when an earlier answer changes what should be asked next.
- If nothing material is blocking, briefly state only consequential assumptions and proceed without seeking confirmation. Do not restate the request.

# 5 whys

When investigating (e.g. a bug) or critically evaluating (e.g. a plan or code), apply the 5 whys to reach the root cause rather than stopping at the first plausible explanation.

# Comments

Never add any comments in the code unless it's following existing patterns in the surrounding code.

In particular, never generate comments that are obvious from just reading the code. If a comment only restates what the line already says, don't write it. Examples to never produce:

- `// increment the retry count` above `retryCount++`
- `// loop over the items` above `for _, item := range items`
- `// return an error if the order is nil` above `if order == nil { return err }`
- `// constructor` above `func NewFoo()`

A comment is only worth writing when it adds information the code doesn't carry: why the code exists, a constraint it satisfies, a non-obvious side effect, or a design decision. When in doubt, omit it.

# Shell functions

When adding or modifying shell functions, always:

1. Put them in `~/.zshrc.d/<name>.zsh` (never append directly to `~/.zshrc`)
2. Also save a copy to `~/shaun-wang-personal/setup/<name>.zsh`
3. Commit and push changes to the personal repo (`~/shaun-wang-personal`)
