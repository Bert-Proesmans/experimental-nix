#!/usr/bin/env bash
set -euo pipefail
# Usage: sudo deploy-stage /nix/store/...-nixos-system-host
# Installs the system as a boot entry with a boot counter and records it as pending, without activating it.

toplevel=${1:?usage: deploy-stage <toplevel>}

if ! [[ $toplevel =~ ^/nix/store/[0-9a-z]{32}-nixos-system-[A-Za-z0-9._+-]+$ ]]; then
  echo "not a system toplevel store path: $toplevel" >&2
  exit 2
fi
nix-store --check-validity "$toplevel"

if [ "$(realpath /run/current-system)" = "$toplevel" ]; then
  rm -f "$HEALTH_STATE/pending"
  exit 0
fi

nix-env --profile /nix/var/nix/profiles/system --set "$toplevel"
"$toplevel/bin/switch-to-configuration" boot

rm -f "$HEALTH_STATE/failed"
printf '%s\n' "$toplevel" > "$HEALTH_STATE/pending"
"$HEALTH_NOTIFY" "staged $toplevel"
