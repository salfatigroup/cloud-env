#!/usr/bin/env bash
# A small repo with one uncommitted change for a reviewer to look at.
set -euo pipefail
git init -q . && git config user.email t@example.com && git config user.name t
mkdir -p src
cat > src/rate_limit.py <<'PY'
import time

class RateLimiter:
    def __init__(self, limit: int, window_s: float):
        self.limit, self.window_s, self.calls = limit, window_s, []

    def allow(self) -> bool:
        now = time.time()
        self.calls = [t for t in self.calls if now - t < self.window_s]
        if len(self.calls) < self.limit:
            self.calls.append(now)
            return True
        return False
PY
git add -A && git commit -qm "rate limiter"
cat > src/rate_limit.py <<'PY'
import time

_calls: dict[str, list[float]] = {}

class RateLimiter:
    def __init__(self, limit: int, window_s: float):
        self.limit, self.window_s = limit, window_s

    def allow(self, key: str) -> bool:
        now = time.time()
        calls = [t for t in _calls.get(key, []) if now - t <= self.window_s]
        if len(calls) <= self.limit:
            calls.append(now)
        _calls[key] = calls
        return len(calls) <= self.limit
PY
