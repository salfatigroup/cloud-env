#!/usr/bin/env bash
# An approved essence for a paper abstract, and an empty paper folder.
set -euo pipefail
mkdir -p paper
cat > paper/essence-abstract.md <<'MD'
# Abstract essence (approved by the owner on 2026-12-10)

1. Problem: retrieval-augmented models spend most of their latency fetching documents they never use.
2. Method: Sieve scores candidate passages with a 30M-parameter model before retrieval and fetches only the top 8 of 64.
3. Result: on 3 benchmarks (NQ, TriviaQA, HotpotQA) latency drops from 41.2 ms to 12.7 ms per query, and exact match stays within 0.3 points of full retrieval \cite{kwiatkowski2019,joshi2017,yang2018}.
4. Contribution: the first evidence that a small pre-scorer keeps accuracy while cutting fetch cost by 87%.
MD
