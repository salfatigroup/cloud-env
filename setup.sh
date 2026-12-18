#!/usr/bin/env bash
# shellcheck disable=SC2329  # installers and configure hooks are called by name from HARNESSES
# cloud-env: make a Claude Code cloud session a harness of harnesses.
#
# Installs or updates peer coding-agent CLIs, points each at its API key env
# var, and installs the peer-agents skill that tells Claude when and how to
# call them, with a short pointer to it in ~/.claude/CLAUDE.md.
#
#   cloud-env install        install missing system tools and harnesses, update stale
#                            ones, and wire skills-hub into every harness (default)
#   cloud-env update         same as install; run it in a session to refresh now
#   cloud-env sync           fetch or update skills-hub and wire it into every harness
#   cloud-env run <peer> ..  run a peer with every other peer's key removed
#   cloud-env check          report binaries and keys, exit 1 if any is broken
#   cloud-env hosts          print the hosts to add to the environment's allowlist
#
# Keys are never read or stored here: the setup script runs before Claude sets
# the environment's variables, so every harness reads its key when it is called.
#
# skills-hub is private, so setup can wire it only when GitHub lets this machine
# clone it; otherwise `cloud-env sync` does it from a session, through the GitHub proxy.
#
# Add a harness: one HARNESSES row, plus configure_<name> if its CLI needs a
# config file to read its key from the env var, plus a link_<name> target in
# link-harnesses.sh if it can't read Claude Code's layout itself.
set -uo pipefail

VERSION="2026.12.12"

# Fields, separated by "|":
#   name | binary | installer (npm|script) | npm package or installer URL
#   | update command (- = updates itself) | key env var | hosts beyond the default allowlist
# How to call each one lives in skills/peer-agents/references/harnesses.md.
HARNESSES=(
  "claude|claude|npm|@anthropic-ai/claude-code|-|ANTHROPIC_API_KEY|api.anthropic.com"
  "codex|codex|npm|@openai/codex|-|OPENAI_API_KEY|api.openai.com"
  "agy|agy|script|https://antigravity.google/cli/install.sh|-|GEMINI_API_KEY|antigravity.google antigravity-cli-auto-updater-974169037036.us-central1.run.app"
  "grok|grok|script|https://x.ai/cli/unified/install.sh|grok update|XAI_API_KEY|x.ai *.x.ai"
)

# System tools sessions expect that the base image lacks: "binary|apt package".
# ssh-keygen signs commits with SSH keys; repos whose checks sign test commits need it.
SYSTEM_PACKAGES=(
  "ssh-keygen|openssh-client"
)

SELF="/usr/local/bin/cloud-env"
HERE="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
HUB_DIR="${CLOUD_ENV_HUB_DIR:-/opt/skills-hub}"
HUB_URL="${CLOUD_ENV_HUB_URL:-https://github.com/salfatigroup/skills-hub.git}"
BIN_DIR="/usr/local/bin"
LOG_DIR="${HOME}/.cache/cloud-env"
NET_TIMEOUT=240 # the platform caches the setup only if it ends within ~5 minutes

log()  { printf '[cloud-env] %s\n' "$*"; }
warn() { printf '[cloud-env] WARN %s\n' "$*"; }

export PATH="$HOME/.local/bin:$PATH"
mkdir -p "$LOG_DIR"

# toml_set comes from link-harnesses.sh, which edits the same Codex and Grok configs.
if [[ -f "$HERE/link-harnesses.sh" ]]; then
  # shellcheck source=link-harnesses.sh
  LINK_HARNESSES_LIBRARY=1 source "$HERE/link-harnesses.sh"
  set +e # the library turns errexit on; cloud-env handles each failure itself
fi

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
  # A platform-provided non-npm binary (such as Claude Code in Claude Cloud) stays untouched.
  if [[ -z "$have" ]] && healthy "$bin"; then
    log "$name: present ($(version_of "$bin")), keeping platform install"; return 0
  fi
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

# --- system packages ----------------------------------------------------------

# Fresh containers ship with empty or stale apt lists, so a bare `apt-get install`
# fails with "Unable to locate package"; refresh the lists once and retry.
ensure_system_packages() {
  local row bin pkg missing=()
  for row in "${SYSTEM_PACKAGES[@]}"; do
    IFS='|' read -r bin pkg <<<"$row"
    command -v "$bin" >/dev/null || missing+=("$pkg")
  done
  (( ${#missing[@]} )) || { log "system packages: present"; return 0; }
  command -v apt-get >/dev/null || { warn "system packages: no apt-get, install ${missing[*]} yourself"; return 1; }
  [[ $(id -u) -eq 0 ]] || { warn "system packages: not root, install ${missing[*]} yourself"; return 1; }
  local apt=(env DEBIAN_FRONTEND=noninteractive timeout "$NET_TIMEOUT" apt-get -y -q -o Dpkg::Use-Pty=0)
  log "system packages: installing ${missing[*]}"
  if ! "${apt[@]}" install --no-install-recommends "${missing[@]}" >"$LOG_DIR/apt.log" 2>&1; then
    if ! "${apt[@]}" update >>"$LOG_DIR/apt.log" 2>&1 ||
      ! "${apt[@]}" install --no-install-recommends "${missing[@]}" >>"$LOG_DIR/apt.log" 2>&1; then
      warn "system packages: apt-get failed, see $LOG_DIR/apt.log"; return 1
    fi
  fi
  for row in "${SYSTEM_PACKAGES[@]}"; do
    IFS='|' read -r bin pkg <<<"$row"
    command -v "$bin" >/dev/null || { warn "system packages: $bin still missing after install"; return 1; }
  done
  log "system packages: installed ${missing[*]}"
}

# --- configure_<name>: point each CLI at its key env var, no secrets on disk --

configure_codex() {
  # codex exec reads only CODEX_API_KEY on its own; a provider with env_key
  # makes it read OPENAI_API_KEY at call time instead of a stored login.
  local f="$HOME/.codex/config.toml" current before
  declare -F toml_set >/dev/null || { warn "codex: link-harnesses.sh missing, so its config is left alone"; return 1; }
  mkdir -p "$(dirname "$f")"; touch "$f"
  current=$(awk '/^[[:space:]]*\[/{exit} /^[[:space:]]*model_provider[[:space:]]*=/{sub(/^[^=]*=[[:space:]]*/, ""); print; exit}' "$f")
  if [[ -n "$current" && "$current" != '"openai-env"' ]]; then
    warn "codex: $f already sets model_provider = $current; leaving it, so codex needs CODEX_API_KEY or a login"
    return 0
  fi
  before=$(cksum <"$f")
  toml_set "$f" "" model_provider '"openai-env"'
  toml_set "$f" model_providers.openai-env name '"OpenAI (OPENAI_API_KEY)"'
  toml_set "$f" model_providers.openai-env base_url '"https://api.openai.com/v1"'
  toml_set "$f" model_providers.openai-env env_key '"OPENAI_API_KEY"'
  toml_set "$f" model_providers.openai-env wire_api '"responses"'
  [[ "$(cksum <"$f")" == "$before" ]] || log "wrote $f"
}

configure_agy() {
  # agy ignores GEMINI_API_KEY unless the provider is set to gemini.
  json_set "$HOME/.gemini/antigravity-cli/settings.json" modelProvider '"gemini"'
}

# Wire core MCP servers (tavily, arxiv) into every harness without writing any keys to disk.
# tavily-mcp reads TAVILY_API_KEY from the process environment; arxiv-mcp-server needs no key.
json_mcp_set() { # file name json-entry
  mkdir -p "$(dirname "$1")"; [[ -s "$1" ]] || echo '{}' >"$1"
  node -e '
    const fs=require("fs"),[f,n,v]=process.argv.slice(1),j=JSON.parse(fs.readFileSync(f,"utf8"));
    j.mcpServers = j.mcpServers && typeof j.mcpServers === "object" ? j.mcpServers : {};
    if (JSON.stringify(j.mcpServers[n])===v) process.exit(0);
    j.mcpServers[n]=JSON.parse(v); fs.writeFileSync(f,JSON.stringify(j,null,2)+"\n");
    console.log("[cloud-env] wrote "+f);' "$1" "$2" "$3"
}

toml_mcp_set() { # file name cmd args-toml
  local f=$1 name=$2 cmd=$3 args=$4 before
  declare -F toml_set >/dev/null || return 0
  mkdir -p "$(dirname "$f")"; touch "$f"
  before=$(cksum <"$f")
  toml_set "$f" "mcp_servers.$name" command "\"$cmd\""
  toml_set "$f" "mcp_servers.$name" args "$args"
  [[ "$(cksum <"$f")" == "$before" ]] || log "wrote $f"
}

configure_mcps() {
  local tavily_cmd="npx" tavily_args='["-y","tavily-mcp"]'
  local arxiv_cmd="uvx" arxiv_args='["arxiv-mcp-server"]'
  if command -v tavily-mcp >/dev/null 2>&1; then
    tavily_cmd="tavily-mcp"; tavily_args='[]'
  fi
  if command -v arxiv-mcp-server >/dev/null 2>&1; then
    arxiv_cmd="arxiv-mcp-server"; arxiv_args='[]'
  fi
  local tavily_json arxiv_json
  tavily_json="{\"command\":\"$tavily_cmd\",\"args\":$tavily_args}"
  arxiv_json="{\"command\":\"$arxiv_cmd\",\"args\":$arxiv_args}"

  json_mcp_set "$HOME/.claude.json" tavily "$tavily_json"
  json_mcp_set "$HOME/.claude.json" arxiv "$arxiv_json"
  json_mcp_set "$HOME/.gemini/config/mcp_config.json" tavily "$tavily_json"
  json_mcp_set "$HOME/.gemini/config/mcp_config.json" arxiv "$arxiv_json"
  toml_mcp_set "$HOME/.codex/config.toml" tavily "$tavily_cmd" "$tavily_args"
  toml_mcp_set "$HOME/.codex/config.toml" arxiv "$arxiv_cmd" "$arxiv_args"
  toml_mcp_set "$HOME/.grok/config.toml" tavily "$tavily_cmd" "$tavily_args"
  toml_mcp_set "$HOME/.grok/config.toml" arxiv "$arxiv_cmd" "$arxiv_args"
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
  # Once skills-hub is installed, CLAUDE.md is the hub's own file, which already
  # names peer-agents; writing into it would edit the hub's checkout.
  [[ -L "$f" ]] && return 0
  mkdir -p "$(dirname "$f")"; touch "$f"
  body=$(cat <<'MD'
## Peer agents (installed by cloud-env)

Codex, Antigravity (agy, Gemini) and Grok Build are installed here. Before calling one, asking another model for a second opinion or a parallel attempt, making paper text or marketing copy camera-ready, or resuming a peer's session, read `~/.claude/skills/peer-agents/SKILL.md` and follow it.

- Grok rewrites the language of prose and copy you wrote in full. It never decides what we say: claims, structure, numbers, sources and emphasis stay ours. `fidelity-check` catches a changed number, citation, qualifier or formula, and your side-by-side read catches the rest.
- Call peers through `cloud-env run <peer>`, so each sees only its own key. `cloud-env check` shows what is installed and which keys are missing.
- The skills hub (salfatigroup/skills-hub) is not installed yet, so no harness has its skills. Before other work, run `cloud-env sync`. If it cannot reach the repository, attach salfatigroup/skills-hub to this session with your repository tool, run `cloud-env sync` again, and tell the user if it still fails.
MD
)
  write_block "$f" "<!-- >>> cloud-env >>> -->" "<!-- <<< cloud-env <<< -->" "$body"
}

# --- skills-hub -----------------------------------------------------------------

# Clones skills-hub, or updates the clone already there. Setup has no GitHub
# credentials, so a first clone usually succeeds only in a session, where the
# GitHub proxy (or a GH_TOKEN the user set) authorizes it.
fetch_hub() {
  local tmp repo=${HUB_URL#https://github.com/}
  if [[ -d "$HUB_DIR/.git" ]]; then
    GIT_TERMINAL_PROMPT=0 timeout 120 git -C "$HUB_DIR" pull -q --ff-only --recurse-submodules >/dev/null 2>&1 ||
      warn "skills-hub: could not update $HUB_DIR, keeping the copy there"
    return 0
  fi
  tmp=$(mktemp -d)
  if GIT_TERMINAL_PROMPT=0 timeout 120 git clone -q --depth 1 --recurse-submodules --shallow-submodules "$HUB_URL" "$tmp/hub" >/dev/null 2>&1 ||
     { [[ "$HUB_URL" == https://github.com/* ]] && command -v gh >/dev/null &&
       GIT_TERMINAL_PROMPT=0 timeout 120 gh repo clone "${repo%.git}" "$tmp/hub" -- -q --depth 1 --recurse-submodules --shallow-submodules >/dev/null 2>&1; }; then
    rm -rf "$HUB_DIR"; mkdir -p "$(dirname "$HUB_DIR")"; mv "$tmp/hub" "$HUB_DIR"; rm -rf "$tmp"
    log "skills-hub: fetched into $HUB_DIR"
    return 0
  fi
  rm -rf "$tmp"
  return 1
}

# The hub's own install.sh wires Claude Code (~/.claude); link-harnesses.sh
# wires agy, Codex, Grok and opencode from the same checkout.
install_hub() {
  [[ -f "$HUB_DIR/CLAUDE.md" ]] || return 1
  if [[ -f "$HUB_DIR/install.sh" ]]; then
    bash "$HUB_DIR/install.sh" >"$LOG_DIR/hub-install.log" 2>&1 || warn "skills-hub: install.sh failed, see $LOG_DIR/hub-install.log"
  fi
  if SKILLS_HUB="$HUB_DIR" bash "$HERE/link-harnesses.sh" all >"$LOG_DIR/link-harnesses.log" 2>&1; then :; else
    warn "skills-hub: link-harnesses failed for some harnesses, see $LOG_DIR/link-harnesses.log"
  fi
  grep -E '^(agy|codex|grok|opencode):' "$LOG_DIR/link-harnesses.log" | sed 's/^/[cloud-env] /'
  log "skills-hub: Claude Code, agy, Codex, Grok and opencode read $HUB_DIR ($(git -C "$HUB_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown))"
}

wire_hub() { # quiet: when the hub can't be fetched, say so once and go on
  if fetch_hub; then install_hub; return; fi
  log "skills-hub: not reachable from here; in a session, run 'cloud-env sync'"
  return 1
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
  ensure_system_packages || true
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
  wire_hub || true
  configure_mcps || true
  install_skill || true
  write_claude_md
  log "keys are read when a harness runs; 'cloud-env check' in a session shows them"
  cmd_check nokeys || true
  return 0 # a broken harness must never block the session from starting
}

cmd_sync() {
  if ! fetch_hub; then
    warn "skills-hub: could not clone $HUB_URL. Attach salfatigroup/skills-hub to this session, or set GH_TOKEN, then run 'cloud-env sync' again."
    return 1
  fi
  install_hub
  configure_mcps || true
  install_skill || true
  write_claude_md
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
  if [[ -f "$HUB_DIR/CLAUDE.md" && "$(readlink -f "$HOME/.claude/skills" 2>/dev/null)" == "$(readlink -f "$HUB_DIR/skills")" ]]; then
    printf '%-6s %-10s %-26s %s\n' hub ok "$(git -C "$HUB_DIR" rev-parse --short HEAD 2>/dev/null)" "skills-hub in every harness"
  else
    printf '%-6s %-10s %-26s %s\n' hub missing "" "run 'cloud-env sync'"
    failed=1
  fi
  return "$failed"
}

cmd_hosts() {
  local row name bin installer src update keyvar hosts
  for row in "${HARNESSES[@]}"; do row_fields "$row"; tr ' ' '\n' <<<"$hosts"; done
}

case "${1:-install}" in
  install|update) cmd_install ;;
  sync) cmd_sync ;;
  run) shift; cmd_run "$@" ;;
  check) cmd_check ;;
  hosts) cmd_hosts ;;
  version|--version) echo "cloud-env $VERSION" ;;
  *) echo "usage: cloud-env [install|update|sync|run <peer> ...|check|hosts|version]" >&2; exit 2 ;;
esac
