#!/usr/bin/env bash
# The contract the real skills-hub install.sh keeps: link this checkout into ~/.claude,
# backing up anything already there, and print one "ok" line per link already in place.
set -euo pipefail
REPO="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$HOME/.claude"
for item in CLAUDE.md skills rules agents; do
  dst="$HOME/.claude/$item"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$REPO/$item" ]; then echo "ok $dst"; continue; fi
  if [ -e "$dst" ] || [ -L "$dst" ]; then mv "$dst" "$dst.bak-fixture"; fi
  ln -s "$REPO/$item" "$dst"
  echo "linked $dst"
done
