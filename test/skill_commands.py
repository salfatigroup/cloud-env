#!/usr/bin/env python3
"""Check every peer command in the skill's reference against the installed CLIs.

    skill_commands.py references/harnesses.md

For each `codex`, `agy` or `grok` command in a backtick span, runs the
subcommand's `--help` and requires every flag the command uses to appear in it,
or in the docs the CLI ships (Grok documents some headless flags only there).
Prints one line per command and exits 1 if any subcommand or flag is gone.
"""
import re
import shlex
import subprocess
import sys
from pathlib import Path

PEERS = ("codex", "agy", "grok")
SHIPPED_DOCS = {"grok": Path.home() / ".grok" / "docs"}


def shipped_docs(binary):
    root = SHIPPED_DOCS.get(binary)
    return "\n".join(f.read_text(encoding="utf-8", errors="ignore") for f in root.rglob("*.md")) if root and root.is_dir() else ""


def commands(markdown):
    for span in re.findall(r"`([^`]+)`", markdown):
        try:
            tokens = shlex.split(span)
        except ValueError:
            continue
        if tokens and tokens[0] in PEERS:
            yield span, tokens


def check(tokens):
    binary, rest = tokens[0], tokens[1:]
    sub = []
    for t in rest:
        if not re.fullmatch(r"[a-z][a-z-]*", t):
            break
        sub.append(t)
    flags = [t.split("=", 1)[0] for t in rest if t.startswith("-") and t not in ("-", "--", "--help")]
    help_cmd = [binary, *sub, "--help"]
    try:
        done = subprocess.run(help_cmd, capture_output=True, text=True, timeout=60)
    except FileNotFoundError:
        return [f"{binary} is not installed"]
    text = done.stdout + done.stderr
    if not text.strip() or re.search(r"unknown (command|subcommand)|unrecognized subcommand", text, re.I):
        return [f"'{' '.join(help_cmd)}' does not exist"]
    listed = lambda f, t: re.search(r"(^|[\s,\[`])" + re.escape(f) + r"(?=[\s,=\]<.`]|$)", t, re.M)
    missing = [f for f in flags if not listed(f, text)]
    if missing:
        docs = shipped_docs(binary)
        missing = [f for f in missing if not listed(f, docs)]
    return [f"'{' '.join(help_cmd)}' no longer lists {f}" for f in missing]


def main(argv):
    failures = 0
    with open(argv[1], encoding="utf-8") as f:
        for span, tokens in commands(f.read()):
            problems = check(tokens)
            print(("  FAIL  " if problems else "  ok    ") + span)
            for p in problems:
                print(f"        {p}")
            failures += bool(problems)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
