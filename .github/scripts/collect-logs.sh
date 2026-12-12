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
# what SCO's production logged, and the issues with their analyses
docker compose exec -T sco iris session IRIS -U SC > "$out/production.log" 2>&1 <<'IRIS'
for sql = "SELECT TOP 200 TimeLogged, Type, ConfigName, SourceClass, SourceMethod, Text FROM Ens_Util.Log WHERE Type IN (2, 3) ORDER BY ID DESC", "SELECT uid, triggerObjectId, impactedObjectId, status, resolutionType, recordCreatedTime FROM SC_Data.Issue WHERE triggerObjectId %STARTSWITH 'HGuard'", "SELECT IssueUid, Decision, Outcome, {fn LENGTH(Analysis)} AS AnalysisLength FROM HGuard_Humidity.IssueNote" write !, sql, ! do ##class(%SQL.Statement).%ExecDirect(, sql).%Display()
halt
IRIS
docker image ls > "$out/images.txt" 2>&1
docker stats --no-stream > "$out/stats.txt" 2>&1
exit 0
