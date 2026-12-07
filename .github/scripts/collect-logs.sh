#!/usr/bin/env bash
# Collects container state and logs into $1 (for the CI artifact when a step fails).
set -uo pipefail
out=${1:?output folder}
mkdir -p "$out"
cd "$(cat "${RUNNER_TEMP:-/tmp}/readme-run/cwd" 2>/dev/null || echo .)" || exit 0
docker compose ps -a > "$out/compose-ps.txt" 2>&1
docker compose logs --no-color --timestamps > "$out/compose-logs.txt" 2>&1
docker compose exec -T sco cat /tmp/hguard-after-start.log > "$out/after-start.log" 2>&1
docker compose exec -T sco sh -c 'tail -n 300 /usr/irissys/mgr/messages.log' > "$out/messages.log" 2>&1
docker image ls > "$out/images.txt" 2>&1
docker stats --no-stream > "$out/stats.txt" 2>&1
exit 0
