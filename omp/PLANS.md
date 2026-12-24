# Plan document format (applies to every plan produced in plan mode)

Every plan must follow this exact skeleton, derived from the Claude Code plan
format. The plan model (plan role) writes the plan; the plan is saved to
`plan.autosaveDir` when approved.

## Required structure

1. `# Title` — one line stating the problem as a decision or outcome, with the
   PR/commit scope in parentheses when known (e.g. `... (PR 2)`).
2. `## Context` — always present. The mechanism, not aspirations: the failing
   code path, incident, or root cause, with real symbol names and `file:line`
   evidence already verified during exploration. Include the exact flow being
   changed when relevant (indented call-chain block).
3. `## Decisions (confirmed)` — when tradeoffs existed, each resolved decision
   as a bullet BEFORE the design, so the design never re-litigates. Include
   what was explicitly ruled out and why.
4. `## Design` / `## Changes` / `## Steps` — the actual work. Numbered
   subsections titled with the concrete file path or symbol they touch
   (e.g. `### 3. Client facade: job/temporal/client.go`). Each step is a
   file-shaped unit of work, so execution is mechanical.
5. `## Verification` / `## Tests` — how the change will be proven: named
   commands, test files, and the edge cases they cover.
6. `## Sources` — when the plan derives from external docs, sheets, ERDs, or
   prior session artifacts, list them.

## Style rules

- Context leads, not goals. First paragraph is the mechanism — verified symbol
  names and file:line references, not aspirations.
- Verified-compatibility blocks inline: claims of safety backed by the search
  that proved them (e.g. `grep: only submit_batch_workflow.go`).
- Tables for matrices and status grids (done/partial/gap per item, tier
  schemes); tight prose paragraphs for causality. No filler between them.
- Every line is evidence, a decision, or a step. No narration, no hedging,
  no options-left-open (those belong in `## Decisions`).
- Behavior ripples and intended changes the reader must not miss get their own
  subsection (e.g. `### Behavior ripple (intended)`).
- Priority tiers / PR-splitting order when the change is too large for one PR.
