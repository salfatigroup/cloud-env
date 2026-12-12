#!/usr/bin/env bash
# Journeys for cloud-env in a clean Ubuntu 24.04 container on x86_64, the
# platform Claude's cloud environments run on. Needs Docker and internet.
#
# J1 cold setup behind the allowlist installs every harness and wires skills-hub into each, under the ~5 min cache limit
# J2 a warm re-run changes no file
# J3 each harness sends its own key and no other; no key reaches disk
# J4 a missing key is reported
# J5 every command the peer-agents skill names exists in the installed CLIs
# J6 a blocked host leaves setup exiting 0 and names the host to allow
# J7 without skills-hub at setup, setup still exits 0 and `cloud-env sync` wires it later
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
docker run --rm --platform "${CLOUD_ENV_TEST_PLATFORM:-linux/amd64}" \
  -v "$ROOT:/src:ro" ubuntu:24.04 bash /src/test/journeys.sh
