#!/usr/bin/env bash
set -euo pipefail
# Usage: health-bootcount /nix/store/...-nixos-system-host
# Arms boot counting (nixos-generation-N+TRIES.conf) on the boot entry that was just installed as default.

shopt -s nullglob
entries="$BOOT_DIR/loader/entries"
toplevel=$(realpath "$1")
booted=$(realpath /run/booted-system 2> /dev/null || true)

for counted in "$entries"/nixos-generation-[0-9]*+*.conf; do
  name=${counted##*/}
  plain=${name%%+*}.conf
  gen=${name#nixos-generation-}
  gen=${gen%%[-+]*}
  if [ ! -e "/nix/var/nix/profiles/system-${gen}-link" ]; then
    rm -f "$counted"
  else
    rm -f "$entries/$plain"
  fi
done

default=$(sed -n 's/^default //p' "$BOOT_DIR/loader/loader.conf")
if [ -z "$default" ] || [ "$toplevel" = "$booted" ] || [ ! -e "$entries/$default" ]; then
  exit 0
fi

mv "$entries/$default" "$entries/${default%.conf}+${BOOT_TRIES}.conf"
