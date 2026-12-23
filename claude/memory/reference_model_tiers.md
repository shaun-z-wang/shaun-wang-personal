---
name: reference-model-tiers
description: Mapping from low/medium/high model tiers to actual model names when spawning subagents
metadata: 
  node_type: memory
  type: reference
  originSessionId: 05054d26-1cfc-4dda-9482-a2a37a57eb74
  modified: 2026-08-28T23:12:38.728Z
---

When the user says "low", "medium", or "high" model for a subagent, map to:

- **low** = GPT 5.6 Luna, extra high effort
- **medium** = GLM 5.2 priority
- **high** = GPT 5.6 SOL

Use these in the Agent tool's `model` parameter when the user specifies a tier instead of a concrete name.
