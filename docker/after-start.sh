#!/bin/sh
# Runs each time the container starts, right after IRIS is up (docker-compose.yml passes it to the
# image's entrypoint as "--after"). The work runs in the background so IRIS startup is never held up:
# it applies AS_OF_DATE and deploys the Business KPIs through the Web Gateway, then writes
# /tmp/hguard-ready, which the container healthcheck waits for.
# If IRIS crashes the process that does this work, it is tried again, which is harmless. The pauses give IRIS the time to
# release what the dead process had locked.
rm -f /tmp/hguard-ready
(
  for try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ $try = 1 ] || echo "The start hook did not finish: try $try of 20"
    iris session IRIS -U SC <<'SCRIPT'
do ##class(HGuard.Setup).AfterStart()
halt
SCRIPT
    [ -f /tmp/hguard-ready ] && break
    sleep 10
  done
) > /tmp/hguard-after-start.log 2>&1 &
exit 0
