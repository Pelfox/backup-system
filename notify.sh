#!/usr/bin/env bash
set -euo pipefail

source "${1:-/etc/restic/betterstack.env}"

: "${HEARTBEAT_URL:?Heartbeat URL is not configured}"

HEARTBEAT_URL="${HEARTBEAT_URL%/}"

RESULT="${SERVICE_RESULT:-unknown}"
CODE="${EXIT_CODE:-unknown}"
STATUS="${EXIT_STATUS:-unknown}"

if [[ "$RESULT" == "success" &&
      "$CODE" == "exited" &&
      "$STATUS" == "0" ]]; then

    URL="$HEARTBEAT_URL"
    echo "[NOTIFY] Reporting successful backup"

else

    URL="$HEARTBEAT_URL/fail"
    echo "[NOTIFY] Reporting failed backup"
    echo "[NOTIFY] Result: $RESULT"
    echo "[NOTIFY] Exit code: $CODE"
    echo "[NOTIFY] Exit status: $STATUS"

fi

if curl \
    --fail \
    --silent \
    --show-error \
    --connect-timeout 10 \
    --max-time 15 \
    --retry 3 \
    --retry-delay 5 \
    --retry-max-time 60 \
    --output /dev/null \
    "$URL"; then

    echo "[NOTIFY] Better Stack notified successfully"

else

    echo "[NOTIFY] Failed to contact Better Stack" >&2
    exit 1

fi