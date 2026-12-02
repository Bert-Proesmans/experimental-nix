#!/usr/bin/env bash
set -euo pipefail
# Usage: health-notify "message"
# Posts the message to the Discord webhook, and never fails the caller.

msg="[$(hostname)] $*"
echo "$msg"

[ -r "$WEBHOOK_FILE" ] || exit 0

payload=$(jq -n --arg content "$msg" '{content: $content}')
curl --silent --show-error --fail --max-time 15 --retry 3 --retry-connrefused \
  -H 'Content-Type: application/json' -d "$payload" "$(head -n1 "$WEBHOOK_FILE")" > /dev/null \
  || echo "webhook delivery failed" >&2
