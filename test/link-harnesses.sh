#!/usr/bin/env bash
# End-to-end check of link-harnesses: runs the real script on the sample hub in
# test/hub-fixture against a scratch HOME and asserts what each harness would load. The
# dotfiles' `nix flake check` runs it on the packaged binary; here `mise run test` runs it
# on link-harnesses.sh: bash test/link-harnesses.sh test/hub-fixture
set -euo pipefail

work=$(mktemp -d)
cp -R "$1" "$work/hub"
chmod -R u+w "$work/hub"
# OPERATING_DISCIPLINE is left unset, so the run proves the default: the hub's own file.
export HOME="$work/home" SKILLS_HUB="$work/hub"
mkdir -p "$HOME"
# Without the Nix package, put this checkout's script on PATH under the packaged name.
if ! command -v link-harnesses >/dev/null; then
  mkdir -p "$work/bin"
  ln -s "$(cd "$(dirname "$0")/.." && pwd)/link-harnesses.sh" "$work/bin/link-harnesses"
  export PATH="$work/bin:$PATH"
fi

fail() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -qxF -- "$2" "$1" || fail "$1 lacks the line: $2"; }
count() { local n=0 f; for f in "$@"; do if [ -e "$f" ]; then n=$((n + 1)); fi; done; echo "$n"; }

agy=$HOME/.gemini/config
codex=$HOME/.codex
grok=$HOME/.grok
opencode=$HOME/.config/opencode/core-skills

# Existing configs with their own tables, keys and a commented header: the run must keep all
# of them and put its keys in the right table.
mkdir -p "$codex" "$grok"
printf 'model = "gpt-x"\n\n[features]\njs_repl = false\n' >"$codex/config.toml"
printf '[models]\ndefault = "grok-4.5"\n\n[cli] # mine\nchannel = "stable"\n' >"$grok/config.toml"

link-harnesses all

# agy: 2 core skills + 2 rules, scoped globs anchored for absolute-path matching, agy tool names.
[ "$(count "$agy"/rules/hub-*.md)" -eq 4 ] || fail "agy: expected 4 rule wrappers"
has "$agy/rules/hub-core-alpha.md" "trigger: always_on"
has "$agy/rules/hub-rule-always-on.md" "trigger: always_on"
has "$agy/rules/hub-rule-scoped.md" "trigger: glob"
has "$agy/rules/hub-rule-scoped.md" 'globs: "**/services/**, **/*.sql, **/.github/workflows/**"'
has "$agy/rules/hub-rule-scoped.md" "@[rule-scoped]($SKILLS_HUB/rules/scoped.md)"
[ -L "$agy/skills" ] || fail "agy: skills is not a link to the hub"
has "$agy/agents/hub-reviewer.md" "subagent: true"
has "$agy/agents/hub-reviewer.md" "mainAgent: false"
[ "$(sed -n '/^tools:/,/^---/p' "$agy/agents/hub-reviewer.md" | grep -c '^  - ')" -eq 3 ] || fail "agy: reviewer should get read_file, run_command, manage_task"
has "$agy/agents/hub-reviewer.md" "  - read_file"
has "$agy/agents/hub-reviewer.md" "  - manage_task"
grep -q "read these skills in full: $agy/skills/alpha/SKILL.md" "$agy/agents/hub-reviewer.md" || fail "agy: reviewer lost its preloaded skill"
[ "$(sed -n '/^tools:/,/^---/p' "$agy/agents/hub-writer.md" | grep -c '^  - ')" -eq 6 ] || fail "agy: an agent with no tools line should get the full set"
[[ $(sed -n 1p "$agy/AGENTS.md") == *link-harnesses* ]] || fail "agy: AGENTS.md lacks the generated marker"

# codex: always-on content inlined in order, scoped rules listed, valid agent TOML.
has "$codex/AGENTS.md" "# Fixture discipline"
has "$codex/AGENTS.md" "# Core skill: alpha"
has "$codex/AGENTS.md" "# Core skill: beta"
has "$codex/AGENTS.md" "## Always on fixture rule"
has "$codex/AGENTS.md" "- Scoped fixture rule: \`$SKILLS_HUB/rules/scoped.md\`, for services/**, **/*.sql, .github/workflows/**"
if grep -q '^@~/' "$codex/AGENTS.md"; then fail "codex: AGENTS.md kept an @-import Codex can't read"; fi
if grep -q 'Fixture body for gamma' "$codex/AGENTS.md"; then fail "codex: inlined a skill CLAUDE.md does not import"; fi
python3 -I - "$codex"/agents/hub-*.toml <<'EOF'
import sys, tomllib
assert len(sys.argv[1:]) == 2, sys.argv[1:]
for path in sys.argv[1:]:
    with open(path, "rb") as f:
        agent = tomllib.load(f)
    assert {"name", "description", "developer_instructions"} <= agent.keys(), path
EOF
[ "$(grep -c '^project_doc_max_bytes = 65536$' "$codex/config.toml")" -eq 1 ] || fail "codex: project_doc_max_bytes missing"
[ -L "$HOME/.agents/skills" ] || fail "codex: ~/.agents/skills not linked"

# grok: core skills and the discipline as live links in its home rules; config keys merged.
[ "$(readlink "$grok/rules/hub-core-alpha.md")" = "$SKILLS_HUB/skills/alpha/SKILL.md" ] || fail "grok: core skill alpha not linked to the hub"
[ -L "$grok/rules/hub-core-beta.md" ] || fail "grok: core skill beta not linked"
[ -L "$grok/rules/hub-operating-discipline.md" ] || fail "grok: operating discipline not linked"
[ "$(count "$grok"/rules/hub-*.md)" -eq 3 ] || fail "grok: expected 3 home rules"
python3 -I - "$codex/config.toml" "$grok/config.toml" <<'EOF'
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    codex = tomllib.load(f)
assert codex["model"] == "gpt-x" and codex["features"] == {"js_repl": False}, codex
assert codex["project_doc_max_bytes"] == 65536, codex
with open(sys.argv[2], "rb") as f:
    grok = tomllib.load(f)
assert grok["models"] == {"default": "grok-4.5"}, grok
assert grok["cli"] == {"channel": "stable", "auto_update": False}, grok
assert grok["skills"]["ignore"] == ["~/.agents/skills/.trash", "~/.claude/skills/.trash"], grok
EOF

# opencode: real copies (its Bun glob skips symlinked files), in CLAUDE.md's order.
[ "$(cd "$opencode" && echo *.md)" = "01-alpha.md 02-beta.md" ] || fail "opencode: wrong core skill files"
[ ! -L "$opencode/01-alpha.md" ] || fail "opencode: core skills must be copies, not links"

# A second run changes nothing it shouldn't.
link-harnesses all >/dev/null
[ "$(grep -c '^project_doc_max_bytes' "$codex/config.toml")" -eq 1 ] || fail "codex: a re-run duplicated project_doc_max_bytes"
[ "$(grep -c '^auto_update' "$grok/config.toml")" -eq 1 ] || fail "grok: a re-run duplicated auto_update"
[ "$(grep -c '^\[cli\]' "$grok/config.toml")" -eq 1 ] || fail "grok: a re-run duplicated the [cli] table"

# A hand-written AGENTS.md is never replaced.
echo "# mine" >"$codex/AGENTS.md"
link-harnesses codex >/dev/null 2>&1
[ "$(cat "$codex/AGENTS.md")" = "# mine" ] || fail "codex: replaced a hand-written AGENTS.md"
rm "$codex/AGENTS.md"
link-harnesses codex >/dev/null

# A broken hub fails loudly and leaves every harness exactly as it was.
snapshot() {
  (cd "$HOME" && find . \( -type f -o -type l \) | sort | while read -r f; do
    printf '%s %s\n' "$f" "$(if [ -f "$f" ]; then cksum <"$f"; else readlink "$f"; fi)"
  done)
}
before=$(snapshot)
echo '@~/.claude/skills/missing/SKILL.md' >>"$SKILLS_HUB/CLAUDE.md"
if link-harnesses all 2>/dev/null; then fail "a missing core skill must fail the run"; fi
[ "$(snapshot)" = "$before" ] || fail "a failed run changed a harness"

echo "link-harnesses e2e: ok"
