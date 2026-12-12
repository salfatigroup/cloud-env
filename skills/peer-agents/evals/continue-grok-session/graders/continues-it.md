---
type: llm
weight: 2
---

Pass if the follow-up is sent into the existing session (`grok -p ... -r <id>` or `-c`) and asks for language only on the hero, keeping its claim. Fail if it opens a new session, or lets Grok change what the hero claims.
