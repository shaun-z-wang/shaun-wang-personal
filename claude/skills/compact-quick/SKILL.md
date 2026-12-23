---
name: compact-quick
description: Write a compact handoff prompt summarizing the current session so the user can /clear (or start a new session) and paste it to continue seamlessly. Use when the user says /compact-quick, "compact this session", "write me a handoff prompt", or "summarize so I can clear context".
---

# Compact Quick

Write a self-contained handoff prompt that lets a fresh session (post-`/clear`) pick up exactly where this one left off.

1. Do NOT run any tools to re-verify or re-explore state. Rely only on what's already in this conversation.
2. Write the prompt in a single fenced code block so it's easy to copy.
3. Structure it as:
   - **Task**: what the user is trying to accomplish (goal, not history)
   - **State**: what's done and verified, what's in progress, what's untested
   - **Key facts**: file paths (absolute), branch/worktree, PR numbers, commands, error messages, decisions made, and any gotchas discovered
   - **Next steps**: the immediate next actions, in order
4. Keep it tight — include only what a fresh agent needs to continue. Cut conversation history, dead ends that were fully resolved, and anything recoverable from the files themselves.
5. After the code block, tell the user in one line: paste this as the first message after `/clear`.

If the session had no substantive work (questions answered, no ongoing task), say so instead of forcing a handoff prompt.
