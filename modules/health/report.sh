#!/usr/bin/env bash
set -euo pipefail
# Usage: health-report
# Tells the operator whether the staged generation is the one that runs, or was rolled back.

[ -r "$HEALTH_STATE/pending" ] || exit 0
pending=$(head -n1 "$HEALTH_STATE/pending")
current=$(realpath /run/current-system)
blessed=$(sed -n 1p "$HEALTH_STATE/blessed" 2> /dev/null || true)

if [ "$pending" != "$current" ]; then
  mv "$HEALTH_STATE/pending" "$HEALTH_STATE/failed"
  "$HEALTH_NOTIFY" "ROLLED BACK: $pending did not come up healthy, running $current"
elif [ "$blessed" != "$current" ]; then
  "$HEALTH_NOTIFY" "running $current but the health gate did not pass and there is no fallback"
else
  rm "$HEALTH_STATE/pending"
  "$HEALTH_NOTIFY" "booted $current, health gate passed"
fi
