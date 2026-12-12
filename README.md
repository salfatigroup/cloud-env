# cloud-env

Turns a Claude Code cloud session into a harness of harnesses: Claude can hand work to Codex, Antigravity (Gemini) and Grok Build, each authenticated by its own API key.

| Harness | Binary | Installed from | Key env var | Updates |
|---|---|---|---|---|
| OpenAI Codex | `codex` | npm `@openai/codex` | `OPENAI_API_KEY` | on each setup run, when npm has a newer version |
| Google Antigravity CLI | `agy` | `antigravity.google/cli/install.sh` | `GEMINI_API_KEY` | itself, on use |
| xAI Grok Build (formerly Cursor) | `grok` | `x.ai/cli/unified/install.sh` | `XAI_API_KEY` | `grok update`, on each setup run |

Setup installs the binaries and writes config only. `~/.codex/config.toml` reads `OPENAI_API_KEY`, agy is set to the Gemini API key, and a block in `~/.claude/CLAUDE.md` tells Claude to call each peer through `cloud-env run <peer>`, which strips every other vendor's key from that peer's environment. No key is read or written to disk, because the setup script runs before Claude sets the environment's variables.

## Set up a Claude cloud environment

In the environment's settings (claude.ai/code, environment menu, edit):

1. **Setup script**, pinned to a commit:

   ```bash
   { curl -fsSL https://raw.githubusercontent.com/salfatigroup/cloud-env/<commit-sha>/setup.sh -o /usr/local/bin/cloud-env && chmod +x /usr/local/bin/cloud-env && cloud-env install; } || echo "cloud-env: bootstrap failed, peer agents unavailable"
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

   `raw.githubusercontent.com`, `registry.npmjs.org` and `*.googleapis.com` are on the default list already.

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

Add one row to `HARNESSES` in `setup.sh`: name, binary, label, installer (`npm` or `script`), package or installer URL, update command (`-` when it updates itself), key env var, hosts to allow, and the headless call. The CLAUDE.md table, `cloud-env run`, `check` and `hosts` all read that row. If the CLI needs a config file to read its key, add a `configure_<name>` function, and add a probe proving it sends its key to `test/journeys.sh` J3.

## Test

```bash
mise run lint
mise run test
```

`mise run test` runs five journeys in Ubuntu 24.04 on x86_64 under Docker, behind a proxy that allows only the default hosts and `cloud-env hosts`: a cold setup with no keys, a warm re-run that must change no file, a session in which each harness must send its own key and no other (with no key written to disk), a missing key, and a blocked host. CI runs both daily, because the vendors change their installers without notice.
