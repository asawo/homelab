#!/bin/bash
set -uo pipefail

# Runs from cron every 5 minutes. Pings Healthchecks.io only while the
# monitoring itself is healthy, so a dead Pi, power cut, internet outage or
# crashed container all show up there as a missed ping.

ENV_FILE="${ENV_FILE:-/opt/pi/.env}"
# shellcheck disable=SC1090
[ -f "$ENV_FILE" ] && source "$ENV_FILE"
: "${HEALTHCHECKS_URL:?HEALTHCHECKS_URL not set (add it to $ENV_FILE)}"

CHECKS=(
  "gatus=http://127.0.0.1:8080/health"
  "beszel=http://127.0.0.1:8090/api/health"
)

for check in "${CHECKS[@]}"; do
  if ! curl -fsS --max-time 10 -o /dev/null "${check#*=}"; then
    echo "${check%%=*} is unhealthy, skipping heartbeat"
    exit 1
  fi
done

curl -fsS --max-time 10 --retry 3 -o /dev/null "$HEALTHCHECKS_URL"
