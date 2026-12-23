---
name: gdocs replaceDocumentWithMarkdown link color bleed
description: When writing tables to Google Docs via replaceDocumentWithMarkdown, link styling (blue underline) bleeds into trailing non-link text in the same cell — manual cleanup needed.
type: feedback
originSessionId: bcb6d067-035c-4b77-bb63-c0b79bdecc1b
---
When using `mcp__google-docs__replaceDocumentWithMarkdown` to populate a table, any text after a `[link](url)` inside the same cell renders with the link's blue color (and possibly underline), even though it's plain text in the markdown source.

**Why:** Observed during the 2026-04-21 Relay oncall handoff doc population. User had to manually fix the colors after the write.

**How to apply:**
- When writing tables to Google Docs, prefer putting the link at the *end* of a cell, or put it on its own line, so the bleed has nothing to color.
- Alternatively, warn the user up front that they may need to fix link-color bleed in cells with link + trailing text.
- If precise styling matters, use `insertText` + targeted `updateTextStyle` requests instead of markdown replacement.
