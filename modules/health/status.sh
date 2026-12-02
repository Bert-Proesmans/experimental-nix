#!/usr/bin/env bash
set -euo pipefail
# Usage: health-status
# Prints the deploy state of this host as key=value lines.

echo "current=$(realpath /run/current-system)"
echo "booted=$(realpath /run/booted-system)"
echo "pending=$(sed -n 1p "$HEALTH_STATE/pending" 2> /dev/null || true)"
echo "failed=$(sed -n 1p "$HEALTH_STATE/failed" 2> /dev/null || true)"
echo "blessed=$(sed -n 1p "$HEALTH_STATE/blessed" 2> /dev/null || true)"
echo "blessed_at=$(sed -n 2p "$HEALTH_STATE/blessed" 2> /dev/null || true)"
echo "failed_units=$(systemctl list-units --state=failed --plain --no-legend --no-pager | wc -l)"
echo "now=$(date +%s)"
