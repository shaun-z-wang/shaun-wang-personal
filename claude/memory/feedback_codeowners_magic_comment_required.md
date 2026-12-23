---
name: codeowners-magic-comment-required
description: "Every Ruby file in shoppers/shoppers MUST have an `# owner <symbol>` comment or a `def self.owner` method, or CI fails with \"disallowed ungrouped files detected\""
metadata: 
  node_type: memory
  type: feedback
  originSessionId: e2b2c04a-4461-4f6d-99ce-e841956c828e
---

When transferring CODEOWNERS ownership from one team to another, do NOT just delete the `# owner <symbol>` magic comment from the source file. Replace it with the new team's symbol.

**Why:** `InstacartCITools::OwnerFinder` runs in CI (RSpec coverage step) and enforces that every Ruby file under tracked paths has an owner annotation. A file with no `# owner` comment and no `def self.owner` / `owner :sym` DSL fails the build with:

```
ERROR -- : -1 disallowed ungrouped files detected. Make sure to add owner magic comment or the owner class method to these files: ...
```

This bit on PRs #813540 and #813546 — I removed `# owner enterprise_tools` from the source files (intending to drop them from the EPT auto-gen block) but forgot to add the new team's symbol.

**How to apply:** When transferring ownership of a Ruby file to a different team via a manual CODEOWNERS entry:
1. Change `# owner <old_team>` → `# owner <new_team>` (don't delete it)
2. Also update any runtime DSL (`owner :sym`, `def self.owner`) to match — see [[gdocs-markdown-links]] for similar gotcha patterns
3. Add the manual CODEOWNERS entry pointing to the new GitHub handle

The symbol used in `# owner X` is free-form (the OwnerFinder doesn't validate against a registry). Pick a sensible name matching the existing convention — often the GitHub handle with `-` → `_` (e.g. `inventory-intelligence` → `inventory_intelligence`, `fulfillment-transaction-platform` → `fulfillment_transaction_platform`). Domain CLAUDE.md / AGENTS.md files often spell out the canonical symbol — check there first.
