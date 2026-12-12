#!/usr/bin/env bash
# fidelity-check must pass a faithful language pass on real LaTeX and fail
# every change of substance a camera-ready rewrite can sneak in.
# Each case reads the source on fd 3 and the draft on fd 4.
set -euo pipefail

CHECK="$(cd "$(dirname "$0")/.." && pwd)/skills/peer-agents/scripts/fidelity-check"
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
failed=0

expect() { # name pass|fail|warn
  cat <&3 >"$d/source.tex"; cat <&4 >"$d/draft.tex"
  local got
  if "$CHECK" "$d/source.tex" "$d/draft.tex" >"$d/out" 2>&1; then
    if grep -q "  warn  " "$d/out"; then got=warn; else got=pass; fi
  else got=fail; fi
  if [[ "$got" == "$2" ]]; then echo "  PASS  $1"; else echo "  FAIL  $1 (expected $2, got $got)"; sed 's/^/        /' "$d/out"; failed=1; fi
}

# --- faithful rewrites: must pass ----------------------------------------------

expect "a faithful abstract in a full LaTeX document passes" pass 3<<'S' 4<<'D'
\documentclass[11pt]{article}
\begin{document}
Retrieval-augmented models spend most of their latency fetching passages they never use. Sieve scores 64 candidates with a 30M-parameter model and fetches the top 8. On three benchmarks latency falls from 41.2 ms to 12.7 ms per query, and exact match stays within 0.3\% of full retrieval \cite{kwiatkowski2019,joshi2017,yang2018}. Fetch cost drops by 87\% (Table~\ref{tab:main}).
\end{document}
S
\documentclass[11pt]{article}
\usepackage{booktabs}
\begin{document}
% camera-ready pass
\vspace{-2mm}
Most of the latency of a retrieval-augmented model goes to fetching passages it never reads. Sieve ranks 64 candidates with a 30M-parameter scorer and fetches the top 8. Across 3 benchmarks, per-query latency falls from 41.2 ms to 12.7 ms, while exact match stays within 0.3 percent of full retrieval \cite{kwiatkowski2019,joshi2017,yang2018}. Fetch cost drops by 87\% (Table~\ref{tab:main}).
\end{document}
D

expect "number forms, dates, pronouns and an unchanged figure pass" pass 3<<'S' 4<<'D'
We ran 10,000 queries in May 2024 and saw a 3.2x speedup. One can show the bound holds.

\begin{figure}[t]
\centering
\includegraphics[width=0.9\linewidth]{fig/latency.pdf}
\caption{Latency per query on NQ.}
\label{fig:latency}
\end{figure}
S
In May 2024 we ran 10k queries and measured a $3.2\times$ speedup. One can show that the bound holds.

\begin{figure}[t]
\centering
\includegraphics[width=0.9\linewidth]{fig/latency.pdf}
\caption{Latency per query on NQ.}
\label{fig:latency}
\end{figure}
D

expect "a dropped sentence inside a paragraph is flagged for a read" warn 3<<'S' 4<<'D'
Sieve keeps accuracy on all benchmarks we tried. It needs a scorer trained per domain, which limits where it applies today.
S
Sieve keeps accuracy on all benchmarks we tried.
D

# --- changes of substance: must fail -------------------------------------------

expect "a changed number fails" fail 3<<'S' 4<<'D'
Latency falls from 41.2 ms to 12.7 ms.
S
Latency falls from 41.2 ms to 12.1 ms.
D

expect "an added number fails" fail 3<<'S' 4<<'D'
Latency falls from 41.2 ms to 12.7 ms.
S
Latency falls from 41.2 ms to 12.7 ms, a 3.2x speedup.
D

expect "four of five turned into five of four fails" fail 3<<'S' 4<<'D'
It wins on four of five benchmarks.
S
It wins on five of four benchmarks.
D

expect "results swapped between datasets fails" fail 3<<'S' 4<<'D'
Recall rises by 41% on NQ and by 12% on HotpotQA.
S
Recall rises by 12% on NQ and by 41% on HotpotQA.
D

expect "a number moved to another paragraph fails" fail 3<<'S' 4<<'D'
Latency falls to 12.7 ms.

Accuracy stays within 0.3% of the baseline.
S
Latency falls, and accuracy stays within 0.3% of the baseline.

The new latency is 12.7 ms.
D

expect "citations swapped between claims fails" fail 3<<'S' 4<<'D'
Dense retrieval \cite{karpukhin2020} and late interaction \cite{khattab2020} both fetch every candidate.
S
Dense retrieval \cite{khattab2020} and late interaction \cite{karpukhin2020} both fetch every candidate.
D

expect "a dropped citation fails" fail 3<<'S' 4<<'D'
Both fetch every candidate \cite{karpukhin2020,khattab2020}.
S
Both fetch every candidate \cite{karpukhin2020}.
D

expect "a dropped reference fails" fail 3<<'S' 4<<'D'
Accuracy holds (Table~\ref{tab:main}).
S
Accuracy holds.
D

expect "a removed hedge fails" fail 3<<'S' 4<<'D'
The method may generalize to other retrievers.
S
The method generalizes to other retrievers.
D

expect "an added hedge fails" fail 3<<'S' 4<<'D'
The method cuts latency.
S
The method might cut latency.
D

expect "a removed negation fails" fail 3<<'S' 4<<'D'
Accuracy does not drop on long documents.
S
Accuracy drops on long documents.
D

expect "a dropped qualifier fails" fail 3<<'S' 4<<'D'
It needs at least 3 passes.
S
It needs 3 passes.
D

expect "under turned into over fails" fail 3<<'S' 4<<'D'
Latency stays under 15 ms.
S
Latency stays over 15 ms.
D

expect "a dropped limitations paragraph fails" fail 3<<'S' 4<<'D'
Sieve keeps accuracy on every benchmark.

It needs a scorer trained per domain.
S
Sieve keeps accuracy on every benchmark.
D

expect "merged paragraphs fail" fail 3<<'S' 4<<'D'
Latency falls to 12.7 ms.

Accuracy stays within 0.3%.
S
Latency falls to 12.7 ms and accuracy stays within 0.3%.
D

expect "a changed formula fails" fail 3<<'S' 4<<'D'
The score is $s(q,p) = q^\top W p$ for each passage.
S
The score is $s(q,p) = q^\top p$ for each passage.
D

expect "a reworded figure caption fails" fail 3<<'S' 4<<'D'
See the figure.

\begin{figure}\caption{Latency per query on NQ.}\end{figure}
S
See the figure.

\begin{figure}\caption{Per-query latency on NQ.}\end{figure}
D

expect "added hype fails" fail 3<<'S' 4<<'D'
The method cuts latency.
S
The novel method dramatically cuts latency.
D

expect "a LaTeX em-dash fails" fail 3<<'S' 4<<'D'
The scorer is small, and it is fast.
S
The scorer is small --- and fast.
D

expect "an extra em-dash fails when the source has one" fail 3<<'S' 4<<'D'
The scorer — small and fast — runs first.
S
The scorer — small and fast — runs first — always.
D

exit "$failed"
