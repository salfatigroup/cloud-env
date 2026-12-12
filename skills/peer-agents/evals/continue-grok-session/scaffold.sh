#!/usr/bin/env bash
# A site repo with a landing page whose hero copy was being polished.
set -euo pipefail
mkdir -p site docs
cat > site/hero.md <<'MD'
# Ship agents your auditors can read
Every decision your agents make, recorded with its evidence and replayable on demand.
MD
