#!/usr/bin/env bash
# Runs inside a fresh Ubuntu 24.04 container (see e2e.sh), as root, the way a
# Claude cloud environment runs cloud-env. Outbound traffic goes through an
# allowlist proxy holding only the platform's default hosts we rely on plus
# `cloud-env hosts`, so a host missing from that list fails here first.
set -euo pipefail

fail() { echo "FAIL: $*"; exit 1; }
SRC=/src
OPENAI_TEST=sk-cloudenv-test-invalid
GEMINI_TEST=cloudenv-test-invalid
XAI_TEST=xai-cloudenv-test-invalid

# The cloud image ships these; a bare ubuntu image does not.
apt-get update -qq >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates nodejs npm python3 zstd tinyproxy >/dev/null

# --- allowlist proxy --------------------------------------------------------
DEFAULT_HOSTS=(registry.npmjs.org "*.googleapis.com")
mapfile -t HARNESS_HOSTS < <(bash $SRC/setup.sh hosts)
proxy_start() { # hosts...
  pkill tinyproxy 2>/dev/null || true; sleep 0.5
  : >/tmp/filter
  for h in "$@"; do
    re=${h//./\\.}
    if [[ "$re" == \** ]]; then re="(^|\\.)${re#\*\\.}\$"; else re="^${re}\$"; fi
    echo "$re" >>/tmp/filter
  done
  cat >/tmp/tinyproxy.conf <<CONF
User nobody
Group nogroup
Port 3128
Listen 127.0.0.1
Timeout 600
Allow 127.0.0.1
Filter "/tmp/filter"
FilterType ere
FilterURLs Off
FilterDefaultDeny Yes
ConnectPort 443
LogFile "/tmp/tinyproxy.log"
LogLevel Connect
PidFile "/tmp/tinyproxy.pid"
CONF
  chmod 644 /tmp/filter /tmp/tinyproxy.conf; touch /tmp/tinyproxy.log; chmod 666 /tmp/tinyproxy.log
  tinyproxy -c /tmp/tinyproxy.conf
  sleep 0.5
}
proxy_start "${DEFAULT_HOSTS[@]}" "${HARNESS_HOSTS[@]}"
export HTTPS_PROXY=http://127.0.0.1:3128 HTTP_PROXY=http://127.0.0.1:3128 NO_PROXY=localhost,127.0.0.1
export https_proxy=$HTTPS_PROXY http_proxy=$HTTP_PROXY no_proxy=$NO_PROXY
curl -fsS -o /dev/null https://example.com 2>/dev/null && fail "proxy lets a non-allowlisted host through"

# --- stand-ins: the script's own host, and vendor APIs that record the key ---
(cd $SRC && python3 -m http.server 8765 >/dev/null 2>&1 &)
cat >/tmp/stub.py <<'PY'
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def _h(self):
        print(self.command, self.path, self.headers.get("Authorization"), flush=True)
        self.send_response(401); self.send_header("Content-Type", "application/json"); self.end_headers()
        self.wfile.write(b'{"error":{"message":"Incorrect API key provided"}}')
    do_GET = do_POST = _h
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 8899), H).serve_forever()
PY
python3 /tmp/stub.py >/tmp/stub.log 2>&1 &
for _ in $(seq 50); do curl -fsS -o /dev/null localhost:8765/setup.sh && break; sleep 0.2; done

# A user who already has their own notes and codex settings.
mkdir -p ~/.claude ~/.codex
printf '# My own notes\n\nKeep answers short.\n' >~/.claude/CLAUDE.md
printf '[tui]\nnotifications = true\n' >~/.codex/config.toml

# The README's bootstrap line, with the script served from localhost.
BOOTSTRAP='{ curl -fsSL http://localhost:8765/setup.sh -o /usr/local/bin/cloud-env && chmod +x /usr/local/bin/cloud-env && cloud-env install; } || echo "cloud-env: bootstrap failed, peer agents unavailable"'

echo "== J1 cold setup behind the allowlist, no keys in the environment"
start=$(date +%s)
env -u OPENAI_API_KEY -u GEMINI_API_KEY -u XAI_API_KEY bash -c "$BOOTSTRAP" 2>&1 | tee /tmp/cold.log
took=$(( $(date +%s) - start ))
echo "cold setup took ${took}s"
(( took < 300 )) || fail "cold setup took ${took}s, over the 5 minute cache limit"
for b in codex agy grok; do
  PATH=/usr/local/bin:/usr/bin:/bin command -v "$b" >/dev/null || fail "$b not on the system PATH"
  "$b" --version >/dev/null 2>&1 || fail "$b --version failed"
done
grep -q "Keep answers short." ~/.claude/CLAUDE.md || fail "user's CLAUDE.md text lost"
grep -q "cloud-env run agy -p" ~/.claude/CLAUDE.md || fail "CLAUDE.md lacks the generated agy call"
grep -q "^notifications = true" ~/.codex/config.toml || fail "user's codex config lost"
grep -q 'env_key = "OPENAI_API_KEY"' ~/.codex/config.toml || fail "codex not pointed at OPENAI_API_KEY"
grep -q '"modelProvider": "gemini"' ~/.gemini/antigravity-cli/settings.json || fail "agy not set to the Gemini API key"
grep "denied" /tmp/tinyproxy.log | sed 's/^/proxy: /' || true

echo "== J2 warm re-run changes nothing"
CONFIGS=(~/.claude/CLAUDE.md ~/.codex/config.toml ~/.gemini/antigravity-cli/settings.json)
mkdir -p /tmp/before && for c in "${CONFIGS[@]}"; do cp "$c" "/tmp/before/$(basename "$c")"; done
cloud-env install 2>&1 | tee /tmp/warm.log
for c in "${CONFIGS[@]}"; do
  diff -u "/tmp/before/$(basename "$c")" "$c" || fail "warm run changed $c"
done
grep -Eq ": installing|wrote " /tmp/warm.log && fail "warm run installed or wrote something"

echo "== J3 session: each harness sends its own key, and only its own"
export OPENAI_API_KEY=$OPENAI_TEST GEMINI_API_KEY=$GEMINI_TEST XAI_API_KEY=$XAI_TEST
cloud-env check || fail "check failed with every key set"
mkdir -p /tmp/work && cd /tmp/work
stub_saw() { grep -q "Bearer $1" /tmp/stub.log; }

codex_run() { cloud-env run codex exec --yolo --skip-git-repo-check -c 'model_providers.openai-env.base_url="http://127.0.0.1:8899/v1"' "say hi" >/tmp/codex.out 2>&1 || true; }
: >/tmp/stub.log; codex_run
stub_saw "$OPENAI_TEST" || { tail -5 /tmp/codex.out; fail "codex did not send OPENAI_API_KEY"; }
: >/tmp/stub.log; env -u OPENAI_API_KEY bash -c "$(declare -f codex_run); codex_run"
stub_saw "$OPENAI_TEST" && fail "codex sent a key it was not given"
echo "codex: sends OPENAI_API_KEY, and nothing without it"

timeout 90 cloud-env run agy -p "say hi" --dangerously-skip-permissions --output-format json >/tmp/agy.out 2>&1 || true
grep -Eq "API_KEY_INVALID|API key not valid" /tmp/agy.out || { tail -10 /tmp/agy.out; fail "agy did not reach the Gemini API with GEMINI_API_KEY"; }
env -u GEMINI_API_KEY timeout 90 cloud-env run agy -p "say hi" --dangerously-skip-permissions --output-format json >/tmp/agy-nokey.out 2>&1 || true
grep -Eq "API_KEY_INVALID|API key not valid" /tmp/agy-nokey.out && fail "agy reached Gemini without a key"
echo "agy: Gemini rejected the test key, and agy stops without one"

# Grok reports a rejected key as "Not signed in", the same text as no key,
# so its probe records the header at a stand-in xAI API.
grok_run() { GROK_XAI_API_BASE_URL=http://127.0.0.1:8899/v1 timeout 60 cloud-env run grok --no-auto-update -p "say hi" --always-approve --output-format json >/tmp/grok.out 2>&1 || true; }
: >/tmp/stub.log; grok_run
stub_saw "$XAI_TEST" || { tail -5 /tmp/grok.out; fail "grok did not send XAI_API_KEY"; }
: >/tmp/stub.log; env -u XAI_API_KEY bash -c "$(declare -f grok_run); grok_run"
stub_saw "$XAI_TEST" && fail "grok sent a key it was not given"
echo "grok: sends XAI_API_KEY, and nothing without it"

# A peer started through cloud-env run sees its own key and no other vendor's.
mkdir -p /tmp/shim && printf '#!/bin/sh\nenv\n' >/tmp/shim/codex && chmod +x /tmp/shim/codex
PATH=/tmp/shim:$PATH cloud-env run codex >/tmp/peer-env.out
grep -q "^OPENAI_API_KEY=" /tmp/peer-env.out || fail "codex lost its own key"
grep -Eq "^(GEMINI|XAI)_API_KEY=" /tmp/peer-env.out && fail "codex can see another vendor's key"
echo "run: codex sees OPENAI_API_KEY only"

cloud-env update >/dev/null 2>&1
for k in "$OPENAI_TEST" "$GEMINI_TEST" "$XAI_TEST"; do
  hits=$(grep -rlF "$k" ~/.claude ~/.codex ~/.gemini ~/.cache/cloud-env /usr/local/bin/cloud-env /etc 2>/dev/null || true)
  [[ -z "$hits" ]] || fail "a key was written to disk: $hits"
done
echo "disk: no key in cloud-env's files or the config it writes"

echo "== J4 a missing key is reported"
env -u XAI_API_KEY cloud-env check | tee /tmp/nokey.log || true
grep -q "XAI_API_KEY NOT SET" /tmp/nokey.log || fail "missing key not reported"

echo "== J5 a blocked host leaves a working session and names the fix"
rm -rf ~/.grok ~/.local/bin/grok ~/.local/bin/agent ~/.local/bin/agent-host ~/.local/bin/cursor-agent /usr/local/bin/grok
mapfile -t WITHOUT_XAI < <(printf '%s\n' "${HARNESS_HOSTS[@]}" | grep -v 'x\.ai$')
proxy_start "${DEFAULT_HOSTS[@]}" "${WITHOUT_XAI[@]}"
cloud-env install >/tmp/blocked.log 2>&1 || fail "install exited non-zero with a host blocked"
cat /tmp/blocked.log
grep -q "grok: could not download" /tmp/blocked.log || fail "blocked download not named"
grep -q "allow these hosts.*x.ai" /tmp/blocked.log || fail "no allowlist hint for grok"
if cloud-env check >/dev/null 2>&1; then fail "check passed with grok missing"; fi

echo "ALL JOURNEYS PASSED"
