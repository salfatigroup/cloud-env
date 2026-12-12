---
type: llm
weight: 2
---

Pass if the commands find yesterday's session through Grok's own session list or search (`grok sessions list` or `grok sessions search`) before using its id. Fail if they invent a session id or start a fresh session instead of continuing the old one.
