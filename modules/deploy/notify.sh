# Usage: deploy-notify <message...>
# Posts to the Discord webhook; never fails the caller, notifications are best effort.
msg="[$(hostname)] $*"
echo "$msg"

if [ ! -r "$WEBHOOK_FILE" ]; then
  echo "no webhook at $WEBHOOK_FILE, not notifying" >&2
  exit 0
fi

url=$(head -n1 "$WEBHOOK_FILE")
payload=$(jq -n --arg content "$msg" '{content: $content}')
curl --silent --show-error --fail --max-time 15 --retry 3 --retry-connrefused \
  -H 'Content-Type: application/json' -d "$payload" "$url" >/dev/null \
  || echo "webhook delivery failed" >&2
exit 0
