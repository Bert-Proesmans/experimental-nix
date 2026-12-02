#!/usr/bin/env bash
set -euo pipefail
# Usage: health-gate
# Fails the boot of an unhealthy generation, so that the boot counter leads back to the previous one.

current=$(realpath /run/current-system)
deadline=$((SECONDS + GATE_TIMEOUT))

while :; do
  reasons=()
  systemctl is-active --quiet multi-user.target || reasons+=("multi-user.target not reached")

  failed=$(systemctl list-units --state=failed --plain --no-legend --no-pager | awk '{print $1}' | grep -v '^deploy-' || true)
  [ -z "$failed" ] || reasons+=("failed units: ${failed//$'\n'/ }")

  [ -n "$(ss -Hltn "sport = :$SSH_PORT")" ] || reasons+=("nothing listens on tcp/$SSH_PORT")

  [ "$REQUIRE_TAILSCALE" = 0 ] || [ -n "$(tailscale ip -4 2> /dev/null)" ] || reasons+=("no tailnet address")

  [ "${#reasons[@]}" -gt 0 ] || break

  if [ "$SECONDS" -ge "$deadline" ]; then
    "$HEALTH_NOTIFY" "health gate failed on $current: ${reasons[*]}"
    trial=/sys/firmware/efi/efivars/LoaderBootCountPath-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f
    fallback=$(compgen -G "$BOOT_DIR/loader/entries/nixos-generation-[0-9]*.conf" | grep -v '+' || true)
    if [ -e "$trial" ] && [ -n "$fallback" ]; then
      systemctl reboot
    fi
    exit 1
  fi
  sleep 5
done

printf '%s\n%s\n' "$current" "$(date +%s)" > "$HEALTH_STATE/blessed"
