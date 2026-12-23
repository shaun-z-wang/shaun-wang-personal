---
name: erd-writing-style
description: "Shaun's preferred ERD / design-doc writing style — match it when drafting or editing his eng design docs"
metadata: 
  node_type: memory
  type: reference
  originSessionId: 14bcde15-c813-4ffe-b1db-9751f07dc842
---

Reference style distilled from Shaun's "ERD: 3P Delivery Pickup Dropoff Verification" (gdoc `1XyN5Zx-_UClyq7sONJSs3-g9VJ_CrJ-Zh9EA_hQG0aw`). Match these conventions when drafting or editing his design docs.

**Top-level skeleton (H1s, in order):** Problem Statement → Goals & Key Metrics → Non Goals → Dependencies → Stakeholders Review → Architecture (Design, Data Flow, then Outbound/Inbound/Storage subsections) → Tradeoffs → Undecided Topics → Scalability Considerations → Latency Considerations → Error Handling → QA → What could go wrong / edge cases → Milestones/Timeline → Experiment Plan → Rollout Plan → Monitoring → Appendix (Relevant Docs, 1P Existing State, Glossary, Timeline, Retro).

**Voice & format:**
- Bullet-dominant, deeply nested, terse fragments — not prose paragraphs. Header metadata in a small table.
- Decisions are the centerpiece: each written as a `Decision: <the decision>` H3 followed by **Pro** / **Con** (sometimes **Drawbacks** / **Recommendation:**) bullet lists. Candid about imperfect tradeoffs ("Not the ideal architecture… accepted only because the real fix isn't feasible now"; "I don't see any").
- First-person recommendations ("I recommend…").
- Ground every claim in code: full `/home/bento/carrot/...` paths **with line numbers** (e.g. `order_delivery_special_requirements_service.rb:136`).
- Explicitly label **existing vs new**: tag steps `(reuse existing logic)`, `(new logic — not in 1P)`, and have "Existing 1P Support To Reuse or Reference" lists.
- Inline proto / JSON / code blocks, each field annotated with `--` or `//` comments.
- Risk/compliance call-outs flagged with ⚠️.
- "Features we won't build now" bullets to scope out non-goals.
- Edge cases as scenario → Immediate impact → Recovery/Solve triples.
- Tables for structured comparisons (stakeholder sign-off, 1P-existing-state matrices).

**Per-RPC / endpoint design block (required for every new RPC):** lead each RPC subsection with a small key/value table, then the full proto schema below it. Fields, in order:
- **Service** — fully-qualified gRPC service (e.g. `instacart.fulfillment.domains.packing.v1.PackagesService`).
- **Endpoint** — the new RPC method name.
- **Mirrors** — which existing API/RPC it wraps or is modeled on (if applicable), with a one-line "why".
- **Placement(s)** — full `/home/bento/carrot/...` paths for proto, handler, and adapter/service files it touches.
- **Caller** — who invokes it.
- Then: **full proto schema definition** (request/response/enums), each field annotated with `//` comments and `[Name]` attribution.

The plan doc at `/home/bento/.claude/plans/don-t-update-the-erd-reflective-sparkle.md` was written to mirror this ERD. Related: [[feedback-gdocs-markdown-links]].
