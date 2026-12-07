#!/bin/sh
# Runs each time the container starts, right after IRIS is up (docker-compose.yml passes it to the
# image's entrypoint as "--after"). The work runs in the background so IRIS startup is never held up:
# it applies AS_OF_DATE and deploys the Business KPIs through the Web Gateway, then writes
# /tmp/hguard-ready, which the container healthcheck waits for.
rm -f /tmp/hguard-ready
(
  iris session IRIS -U SC <<'SCRIPT'
do ##class(HGuard.Setup).AfterStart()
halt
SCRIPT
) > /tmp/hguard-after-start.log 2>&1 &
exit 0
