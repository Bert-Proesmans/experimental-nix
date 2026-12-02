#!/usr/bin/env bash
set -euo pipefail
# Usage: command="deploy-ssh-gate" in authorized_keys, the client runs: ssh deploy@host status
# Limits the controller key to the verbs: nix-daemon --stdio, stage <toplevel>, reboot, status.

read -r -a argv <<< "${SSH_ORIGINAL_COMMAND:-}"

case "${argv[*]:-}" in
  "nix-daemon --stdio" | "nix daemon --stdio") exec "$NIX_DAEMON" --stdio ;;
  "stage "*) exec "$SUDO" "$STAGE" "${argv[1]}" ;;
  reboot) exec "$SUDO" "$REBOOT" ;;
  status) exec "$STATUS" ;;
  *)
    echo "denied" >&2
    exit 1
    ;;
esac
