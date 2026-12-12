# Harness commands

Read this when you start, continue, fork, list or export a peer's session. Checked on 2026-12-12 against codex-cli 0.177.3, agy 1.5.30, grok 2.0.15 and Claude Code 2.1.337, from each CLI's `--help` and its docs. These CLIs change monthly: where a command here fails, read the peer's `--help`, follow it and say so. The cloud-env repo's `test/journeys.sh` checks every codex, agy and grok subcommand and flag below against the installed CLIs, daily.

Where `cloud-env` exists, write `cloud-env run` in front of a command, so the peer sees only its own key: `codex exec --json ...` becomes `cloud-env run codex exec --json ...`. `<task>` is the brief, for example `"$(cat $RUN/brief.md)"`. Resume a session in the mode you started it.

## OpenAI Codex (`codex`)

| Need | Command |
|---|---|
| Start, may edit | `codex exec --json --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check -o $RUN/last.md "<task>"` |
| Start, read-only | `codex exec --json --sandbox read-only --skip-git-repo-check -o $RUN/last.md "<task>"` |
| Review a diff | `codex review "<what to look for>"`; `codex review --help` says which changes it compares |
| Session id | The `thread_id` of the first event: `jq -r 'select(.type=="thread.started").thread_id' $RUN/out.jsonl` |
| Continue, may edit | `codex exec resume --json --dangerously-bypass-approvals-and-sandbox <id> "<follow-up>"`, or `--last` in place of the id for the newest |
| Continue, read-only | `codex exec resume --json -c sandbox_mode="read-only" <id> "<follow-up>"` |
| Fork | `codex exec fork --json <id> "<prompt>"`, with the start row's mode flag |
| List | `ls -t ~/.codex/sessions/*/*/*/*.jsonl` |
| Transcript | The rollout file: `find ~/.codex/sessions -name "*<id>.jsonl"` (one JSON event per line) |
| Model | `codex exec -m <model>` |
| Docs | `codex --help`, `codex features --help`, https://developers.openai.com/codex |

## Google Antigravity (`agy`)

| Need | Command |
|---|---|
| Start, may edit | `agy -p "<task>" --dangerously-skip-permissions --output-format stream-json` |
| Start, read-only | `agy -p "<task>" --mode plan --output-format stream-json` |
| Session id | `conversation_id` on every event: `jq -r 'select(.event=="init").conversation_id' $RUN/out.jsonl`; with `--output-format json` it is `.conversation_id` |
| Continue, may edit | `agy -p "<follow-up>" --conversation <id> --dangerously-skip-permissions --output-format stream-json` |
| Continue, read-only | `agy -p "<follow-up>" --conversation <id> --mode plan --output-format stream-json` |
| Fork | None in 1.5.30: start a new conversation whose brief quotes the transcript you saved |
| List | `agy conversations list` |
| Transcript | No export command, and conversations are stored in a database, not files: the `stream-json` output you saved in `$RUN/out.jsonl` is the transcript, so a conversation you did not start has none to pull back |
| Model | `agy --model <model>`; `agy models` lists them; `agy --effort <level>` sets reasoning effort |
| Docs | `agy --help`, `agy changelog`, https://antigravity.google/docs/cli/reference |

agy reads `GEMINI_API_KEY` only when `modelProvider` is `gemini` in `~/.gemini/antigravity-cli/settings.json`; cloud-env sets it.

## xAI Grok Build (`grok`, formerly the Cursor CLI)

| Need | Command |
|---|---|
| Start, may edit | `grok --no-auto-update -p "<task>" --always-approve --output-format json` |
| Start, read-only | `grok --no-auto-update -p "<task>" --permission-mode plan --output-format json` |
| Session id | `.sessionId` of the JSON result |
| Continue, may edit | `grok --no-auto-update -p "<follow-up>" --resume <id> --always-approve --output-format json` |
| Continue, read-only | `grok --no-auto-update -p "<follow-up>" --resume <id> --permission-mode plan --output-format json` |
| Fork | Add `--fork-session` to a continue |
| List | `grok sessions list`, or `grok sessions search <words>` |
| Transcript | `grok export <id> $RUN/transcript.md` (Markdown; the path must not exist yet); raw files in `~/.grok/sessions/<folder>/<id>/` |
| Model | `grok --model <model>`; `grok models` lists them |
| Docs | `~/.grok/docs/user-guide/` ships with the CLI (headless: `14-headless-mode.md`, sessions: `17-sessions.md`), https://docs.x.ai/build |

Grok reports a rejected `XAI_API_KEY` as "Not signed in", the same text as a missing one.

## Claude Code (`claude`)

| Need | Command |
|---|---|
| Start | `claude -p "<task>" --output-format json --model <alias>` |
| Start in the background | `claude --bg "<task>"`; `claude agents` lists, `claude logs <id>` prints, `claude attach <id>` opens |
| Start in the cloud | `claude --cloud "<task>"`, or in a cloud session the session tools (create a session, send it a message, list its events) |
| Pull a cloud session to this machine | `claude --teleport <id>` |
| Session id | `.session_id` of the JSON result |
| Continue | `claude -p --resume <id> "<follow-up>"` |
| Fork | Add `--fork-session` to a continue |
| Transcript | `~/.claude/projects/<folder>/<id>.jsonl`, where `<folder>` is the working directory with every character other than a letter or digit replaced by `-` |
| Docs | `claude --help`, https://code.claude.com/docs |
