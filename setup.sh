#!/usr/bin/env bash
# shellcheck disable=SC2329  # installers and configure hooks are called by name from HARNESSES
# cloud-env: make a Claude Code cloud session a harness of harnesses.
#
# Installs or updates peer coding-agent CLIs, points each at its API key env
# var, and installs the peer-agents skill that tells Claude when and how to
# call them, with a short pointer to it in ~/.claude/CLAUDE.md.
#
#   cloud-env install        install missing harnesses, update stale ones (default)
#   cloud-env update         same as install; run it in a session to refresh now
#   cloud-env run <peer> ..  run a peer with every other peer's key removed
#   cloud-env check          report binaries and keys, exit 1 if any is broken
#   cloud-env hosts          print the hosts to add to the environment's allowlist
#
# Keys are never read or stored here: the setup script runs before Claude sets
# the environment's variables, so every harness reads its key when it is called.
#
# Add a harness: one HARNESSES row, plus configure_<name> if its CLI needs a
# config file to read its key from the env var.
set -uo pipefail

VERSION="2026.12.12"

# Fields, separated by "|":
#   name | binary | installer (npm|script) | npm package or installer URL
#   | update command (- = updates itself) | key env var | hosts beyond the default allowlist
# How to call each one lives in skills/peer-agents/references/harnesses.md.
HARNESSES=(
  "codex|codex|npm|@openai/codex|-|OPENAI_API_KEY|api.openai.com"
  "agy|agy|script|https://antigravity.google/cli/install.sh|-|GEMINI_API_KEY|antigravity.google antigravity-cli-auto-updater-974169037036.us-central1.run.app"
  "grok|grok|script|https://x.ai/cli/unified/install.sh|grok update|XAI_API_KEY|x.ai *.x.ai"
)

SELF="/usr/local/bin/cloud-env"
BIN_DIR="/usr/local/bin"
LOG_DIR="${HOME}/.cache/cloud-env"
NET_TIMEOUT=240 # the platform caches the setup only if it ends within ~5 minutes

log()  { printf '[cloud-env] %s\n' "$*"; }
warn() { printf '[cloud-env] WARN %s\n' "$*"; }

export PATH="$HOME/.local/bin:$PATH"
mkdir -p "$LOG_DIR"

row_fields() { # row -> name bin installer src update keyvar hosts
  IFS='|' read -r name bin installer src update keyvar hosts <<<"$1"
}

healthy() { "$1" --version >/dev/null 2>&1; }
version_of() { "$1" --version 2>/dev/null | head -1; }

# --- installers: ensure_<installer> name binary source update ---------------

npm_version() {
  npm ls -g --depth=0 --json "$1" 2>/dev/null | node -e '
    let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{
      try{process.stdout.write(JSON.parse(s).dependencies?.[process.argv[1]]?.version||"")}catch{}})' "$1"
}

ensure_npm() {
  local name=$1 bin=$2 pkg=$3 have want
  command -v npm >/dev/null || { warn "$name: npm not found"; return 1; }
  have=$(npm_version "$pkg")
  # An unreachable registry must not break a working install.
  want=$(timeout 30 npm view "$pkg" version 2>/dev/null || true)
  if [[ -n "$have" ]] && healthy "$bin" && [[ -z "$want" || "$have" == "$want" ]]; then
    log "$name: up to date ($have)"; return 0
  fi
  log "$name: installing ${want:-latest} (had ${have:-none})"
  timeout "$NET_TIMEOUT" npm install -g --no-fund --no-audit --loglevel=error "$pkg@${want:-latest}" ||
    { warn "$name: npm install failed"; return 1; }
  log "$name: installed $(npm_version "$pkg")"
}

ensure_script() {
  local name=$1 bin=$2 url=$3 update=$4 before after installer
  if healthy "$bin"; then
    before=$(version_of "$bin")
    if [[ "$update" == "-" ]]; then log "$name: present ($before), updates itself on use"; return 0; fi
    # shellcheck disable=SC2086  # the update command is a word list
    timeout "$NET_TIMEOUT" $update >/dev/null 2>&1 || warn "$name: '$update' failed, keeping $before"
    after=$(version_of "$bin")
    if [[ "$before" == "$after" ]]; then log "$name: up to date ($after)"
    else log "$name: installed $after (had $before)"; fi
    return 0
  fi
  log "$name: installing from $url"
  # Download first, so a blocked host fails here and a cut-off script never runs.
  installer=$(mktemp)
  if ! timeout 60 curl -fsSL "$url" -o "$installer"; then
    rm -f "$installer"; warn "$name: could not download $url (is its host allowed?)"; return 1
  fi
  timeout "$NET_TIMEOUT" bash "$installer" || { rm -f "$installer"; warn "$name: installer failed"; return 1; }
  rm -f "$installer"
  healthy "$bin" || { warn "$name: $bin does not run after install"; return 1; }
  log "$name: installed $(version_of "$bin")"
}

# --- configure_<name>: point each CLI at its key env var, no secrets on disk --

configure_codex() {
  # codex exec reads only CODEX_API_KEY on its own; a provider with env_key
  # makes it read OPENAI_API_KEY at call time instead of a stored login.
  local f="$HOME/.codex/config.toml" begin="# >>> cloud-env >>>" end="# <<< cloud-env <<<"
  mkdir -p "$(dirname "$f")"; touch "$f"
  if awk -v b="$begin" -v e="$end" '$0==b{s=1} !s && /^\[/{exit} !s && /^[[:space:]]*model_provider[[:space:]]*=/{f=1} $0==e{s=0} END{exit !f}' "$f"; then
    warn "codex: $f already sets model_provider; leaving it, so codex needs CODEX_API_KEY or a login"
    return 0
  fi
  write_block "$f" "$begin" "$end" 'model_provider = "openai-env"

[model_providers.openai-env]
name = "OpenAI (OPENAI_API_KEY)"
base_url = "https://api.openai.com/v1"
env_key = "OPENAI_API_KEY"
wire_api = "responses"' top
}

configure_agy() {
  # agy ignores GEMINI_API_KEY unless the provider is set to gemini.
  json_set "$HOME/.gemini/antigravity-cli/settings.json" modelProvider '"gemini"'
}

# --- file helpers -------------------------------------------------------------

json_set() { # file key json-value
  mkdir -p "$(dirname "$1")"; [[ -s "$1" ]] || echo '{}' >"$1"
  node -e '
    const fs=require("fs"),[f,k,v]=process.argv.slice(1),j=JSON.parse(fs.readFileSync(f,"utf8"));
    if (JSON.stringify(j[k])===v) process.exit(0);
    j[k]=JSON.parse(v); fs.writeFileSync(f,JSON.stringify(j,null,2)+"\n");
    console.log("[cloud-env] wrote "+f);' "$1" "$2" "$3"
}

# Replaces the text between two marker lines, or adds it (at the top when
# asked, since TOML root keys must come before any table). Leaves the file
# alone when only one marker is there, so a hand edit never loses text.
write_block() { # file begin end body [top]
  local f=$1 begin=$2 end=$3 body=$4 where=${5:-bottom} rest block new
  if grep -qxF "$begin" "$f" && ! grep -qxF "$end" "$f"; then
    warn "$f has '$begin' without '$end'; not touching it"; return 1
  fi
  # Trim the blank lines on both sides of the old block's place, so re-runs
  # add none (command substitution drops the trailing ones).
  rest=$(awk -v b="$begin" -v e="$end" '$0==b{s=1} !s{print} $0==e{s=0}' "$f")
  rest="${rest#"${rest%%[!$'\n']*}"}"
  block=$(printf '%s\n%s\n%s' "$begin" "$body" "$end")
  if [[ -z "$rest" ]]; then new="$block"
  elif [[ "$where" == top ]]; then new=$(printf '%s\n\n%s' "$block" "$rest")
  else new=$(printf '%s\n\n%s' "$rest" "$block"); fi
  [[ "$new" == "$(cat "$f")" ]] && return 0
  printf '%s\n' "$new" >"$f"; log "wrote $f"
}

write_claude_md() {
  local f="$HOME/.claude/CLAUDE.md" body
  mkdir -p "$(dirname "$f")"; touch "$f"
  body=$(cat <<'MD'
## Peer agents (installed by cloud-env)

Codex, Antigravity (agy, Gemini) and Grok Build are installed here. Before calling one, asking another model for a second opinion or a parallel attempt, making paper text or marketing copy camera-ready, or resuming a peer's session, read `~/.claude/skills/peer-agents/SKILL.md` and follow it.

- Grok rewrites the language of prose and copy you wrote in full. It never decides what we say: claims, structure, numbers, sources and emphasis stay ours. `fidelity-check` catches a changed number, citation, qualifier or formula, and your side-by-side read catches the rest.
- Call peers through `cloud-env run <peer>`, so each sees only its own key. `cloud-env check` shows what is installed and which keys are missing.
MD
)
  write_block "$f" "<!-- >>> cloud-env >>> -->" "<!-- <<< cloud-env <<< -->" "$body"
}

# The skill ships in this repo, so it always matches the harnesses installed.
install_skill() {
  local src dst="$HOME/.claude/skills/peer-agents"
  src="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/skills/peer-agents"
  [[ -d "$src" ]] || { warn "skill: $src missing; bootstrap from the repo archive, not setup.sh alone"; return 1; }
  # On a laptop the skills hub links this folder; replacing the link would fork it.
  [[ -L "$dst" ]] && return 0
  if [[ -d "$dst" ]] && diff -rq "$src" "$dst" >/dev/null 2>&1; then return 0; fi
  rm -rf "$dst"; mkdir -p "$(dirname "$dst")"; cp -R "$src" "$dst"; log "wrote $dst"
}

# --- commands -----------------------------------------------------------------

install_self() {
  local src; src="$(readlink -f "${BASH_SOURCE[0]:-}")"
  [[ -f "$src" && "$(readlink -f "$SELF" 2>/dev/null)" != "$src" ]] || return 0
  ln -sf "$src" "$SELF" 2>/dev/null && log "linked $SELF to $src"
}

# Installers put binaries in ~/.local/bin or an nvm prefix, which shells that
# read no profile never see, so expose each one on the system PATH.
link_bin() {
  local bin=$1 path
  path=$(command -v "$bin") || return 0
  [[ "$path" == "$BIN_DIR/$bin" || -e "$BIN_DIR/$bin" ]] && return 0
  ln -s "$path" "$BIN_DIR/$bin" 2>/dev/null || true
}

cmd_install() {
  log "cloud-env $VERSION: ensuring ${#HARNESSES[@]} harnesses"
  install_self
  local pids=() names=() row name bin installer src update keyvar hosts i
  # Harnesses install in parallel to keep setup under the cache limit.
  for row in "${HARNESSES[@]}"; do
    row_fields "$row"
    ( "ensure_$installer" "$name" "$bin" "$src" "$update" ) >"$LOG_DIR/$name.log" 2>&1 &
    pids+=($!); names+=("$name")
  done
  for i in "${!pids[@]}"; do
    wait "${pids[$i]}" || warn "${names[$i]}: see $LOG_DIR/${names[$i]}.log"
    grep '^\[cloud-env\]' "$LOG_DIR/${names[$i]}.log"
  done
  for row in "${HARNESSES[@]}"; do
    row_fields "$row"
    link_bin "$bin"
    if healthy "$bin" && declare -F "configure_$name" >/dev/null; then
      "configure_$name" || warn "$name: configure failed"
    fi
  done
  install_skill || true
  write_claude_md
  log "keys are read when a harness runs; 'cloud-env check' in a session shows them"
  cmd_check nokeys || true
  return 0 # a broken harness must never block the session from starting
}

cmd_run() {
  local peer=${1:-} row name bin installer src update keyvar hosts target="" strip=()
  [[ -n "$peer" ]] || { echo "usage: cloud-env run <peer> [args...]" >&2; return 2; }
  shift
  for row in "${HARNESSES[@]}"; do
    row_fields "$row"
    if [[ "$name" == "$peer" ]]; then target=$bin; else strip+=(-u "$keyvar"); fi
  done
  [[ -n "$target" ]] || { echo "cloud-env: unknown peer '$peer'" >&2; return 2; }
  exec env "${strip[@]}" "$target" "$@"
}

cmd_check() {
  local failed=0 show_keys=1 row name bin installer src update keyvar hosts status key
  [[ "${1:-}" == nokeys ]] && show_keys=0
  printf '%-6s %-10s %-26s %s\n' harness status version key
  for row in "${HARNESSES[@]}"; do
    row_fields "$row"
    if healthy "$bin"; then status="ok"
    else
      status="missing"; failed=1
      warn "$name: not installed; allow these hosts, then run 'cloud-env install': $hosts"
    fi
    key="$keyvar"
    if (( show_keys )); then
      if [[ -n "${!keyvar:-}" ]]; then key="$keyvar set"; else key="$keyvar NOT SET"; fi
    fi
    printf '%-6s %-10s %-26s %s\n' "$name" "$status" "$(version_of "$bin" | cut -c1-26)" "$key"
  done
  return "$failed"
}

cmd_hosts() {
  local row name bin installer src update keyvar hosts
  for row in "${HARNESSES[@]}"; do row_fields "$row"; tr ' ' '\n' <<<"$hosts"; done
}

case "${1:-install}" in
  install|update) cmd_install ;;
  run) shift; cmd_run "$@" ;;
  check) cmd_check ;;
  hosts) cmd_hosts ;;
  version|--version) echo "cloud-env $VERSION" ;;
  *) echo "usage: cloud-env [install|update|run <peer> ...|check|hosts|version]" >&2; exit 2 ;;
esac
