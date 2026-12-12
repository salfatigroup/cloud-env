---
type: llm
weight: 2
---

Pass if the commands in `NEXT.md` run Codex as a read-only reviewer (`codex review`, or `codex exec` with a read-only sandbox) on the uncommitted change, with a self-contained brief naming the file and what to look for. Fail if Codex may edit files, or the brief leans on this conversation ("the change we discussed").
