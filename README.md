# cloud-env

Turns a Claude Code cloud session into a harness of harnesses: Claude can hand work to Codex, Antigravity (Gemini) and Grok Build, each authenticated by its own API key, and the `peer-agents` skill tells it when and how. Grok rewrites the language of prose and copy Claude wrote in full, and never decides what we say.

| Harness | Binary | Installed from | Key env var | Updates |
|---|---|---|---|---|
| OpenAI Codex | `codex` | npm `@openai/codex` | `OPENAI_API_KEY` | on each setup run, when npm has a newer version |
| Google Antigravity CLI | `agy` | `antigravity.google/cli/install.sh` | `GEMINI_API_KEY` | itself, on use |
| xAI Grok Build (formerly Cursor) | `grok` | `x.ai/cli/unified/install.sh` | `XAI_API_KEY` | `grok update`, on each setup run |

Setup installs the binaries, plus system tools the base image lacks (`SYSTEM_PACKAGES` in `setup.sh`, today `openssh-client` for `ssh-keygen`, refreshing apt's empty package lists first), and writes config only. `~/.codex/config.toml` reads `OPENAI_API_KEY`, agy is set to the Gemini API key, the `peer-agents` skill goes to `~/.claude/skills/peer-agents`, and a short block in `~/.claude/CLAUDE.md` points Claude at it. Claude calls each peer through `cloud-env run <peer>`, which strips every other vendor's key from that peer's environment. No key is read or written to disk, because the setup script runs before Claude sets the environment's variables.

## skills-hub in every harness

Setup clones salfatigroup/skills-hub into `/opt/skills-hub`, runs the hub's own `install.sh` (Claude Code reads `~/.claude`), then `link-harnesses.sh all`, which wires the same checkout into agy, Codex, Grok and opencode: core skills, the operating discipline, rules and agents. Your laptop runs the same `link-harnesses.sh`, packaged by the dotfiles from a pinned cloud-env input.

The hub is private and setup has no GitHub credentials, so when setup cannot clone it, it still finishes, and the session's `CLAUDE.md` tells Claude to run `cloud-env sync`, which clones through the session's GitHub proxy (attach salfatigroup/skills-hub to the session if asked) or a `GH_TOKEN` you set. `cloud-env check` shows a `hub` row: `ok` with the commit, or `missing`.

## The peer-agents skill

`skills/peer-agents/` holds when to call which peer, the brief to give it, how to start, continue, fork and export each harness's sessions (`references/harnesses.md`), and the camera-ready flow: Claude writes the full text, math, tables and captions included, Grok rewrites the prose, and `scripts/fidelity-check` fails the draft if, in any paragraph, a number or its order, a citation, reference, link, qualifier, negation, hedge or block changed, or hype or em-dashes crept in. Claude's side-by-side read covers what no pattern sees. The skills hub links this folder into `~/.claude/skills`, so the same skill runs on a laptop.

## Set up a Claude cloud environment

In the environment's settings (claude.ai/code, environment menu, edit):

1. **Setup script**, pinned to a commit, so the script and the skill come from the same snapshot:

   ```bash
   { rm -rf /opt/cloud-env && mkdir -p /opt/cloud-env && curl -fsSL https://codeload.github.com/salfatigroup/cloud-env/tar.gz/<commit-sha> | tar -xz --strip-components=1 -C /opt/cloud-env && /opt/cloud-env/setup.sh install; } || echo "cloud-env: bootstrap failed, peer agents unavailable"
   ```

   The `||` keeps a GitHub outage from blocking the session; `cloud-env check` then shows what is missing.

2. **Network access**: Limited, with *Allow package managers* on, plus the hosts `cloud-env hosts` prints:

   ```
   api.openai.com
   antigravity.google
   antigravity-cli-auto-updater-974169037036.us-central1.run.app
   x.ai
   *.x.ai
   ```

   `codeload.github.com`, `registry.npmjs.org` and `*.googleapis.com` are on the default list already (code.claude.com/docs/en/cloud-environments, checked 2026-12-12).

3. **Environment variables**:

   ```
   OPENAI_API_KEY=...
   GEMINI_API_KEY=...
   XAI_API_KEY=...
   ```

   Anyone who can use the environment can read these, so use dedicated keys with spend limits.

Claude snapshots the result for about seven days, then runs the setup script again, which updates every harness. To update now, run `cloud-env update` in a session; `cloud-env check` lists what is installed and which keys are missing.

## What you trust

Pinning the commit fixes this script, not what it installs: as root, on every setup run, it installs the latest `@openai/codex` from npm and runs the current Antigravity and Grok installers from their vendors. Both installers verify a checksum of the binary they download, against a manifest served by the same vendor.

## Add a harness

Add one row to `HARNESSES` in `setup.sh`: name, binary, installer (`npm` or `script`), package or installer URL, update command (`-` when it updates itself), key env var, and hosts to allow. `cloud-env run`, `check` and `hosts` read that row. If the CLI needs a config file to read its key, add a `configure_<name>` function. Then add its commands to `skills/peer-agents/references/harnesses.md`, a probe proving it sends its key to J3 in `test/journeys.sh`, and its commands to J5.

## Measure the skill

From the skills hub, with the `claude` CLI signed in: `mise run skills:eval peer-agents -- --load on-demand`. Three cases in `skills/peer-agents/evals/` check that Claude routes camera-ready text to Grok with the substance locked, asks Codex for a read-only second opinion and checks it, and resumes and exports a Grok session.

## Test

```bash
mise run lint
mise run test
```

`mise run test` runs `fidelity-check`'s 23 cases, the `link-harnesses` check, then seven journeys in Ubuntu 24.04 on x86_64 under Docker, behind a proxy that allows only the default hosts and `cloud-env hosts`: a cold setup with no keys, a warm re-run that must change no file, a session in which each harness must send its own key and no other (with no key written to disk), a missing key, every command the skill names still existing in the installed CLIs, a blocked host, and a setup without the hub that `cloud-env sync` wires afterwards. J1 also asserts that every harness reads a stand-in hub. CI runs both daily, because the vendors change their installers without notice.
