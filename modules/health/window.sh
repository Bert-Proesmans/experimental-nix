#!/usr/bin/env bash
set -euo pipefail
# Usage: health-window
# Reboots into the staged generation, when there is one waiting.

[ -r "$HEALTH_STATE/pending" ] || exit 0
pending=$(head -n1 "$HEALTH_STATE/pending")
[ "$(realpath /run/current-system)" != "$pending" ] || exit 0

"$HEALTH_NOTIFY" "maintenance window: rebooting into $pending"
systemctl reboot
