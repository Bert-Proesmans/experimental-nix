# Usage: deploy-bootcount <toplevel>
# Runs after the systemd-boot installer, which (re)writes a plain `nixos-generation-N.conf` for every generation and
# points loader.conf at the one being installed. This arms boot counting (`nixos-generation-N+TRIES.conf`) for that
# default entry, unless it is the running system, and keeps the entry set consistent:
#   - a counted entry shadows the plain entry the installer just rewrote for the same generation,
#   - counted entries of garbage collected generations are removed.
entries="$BOOT_DIR/loader/entries"
toplevel=$(realpath "$1")
booted=$(realpath /run/booted-system 2>/dev/null || true)

shopt -s nullglob

# Entries that carry a counter look like nixos-generation-N+TRIES[-DONE].conf (systemd's boot counting naming).
for counted in "$entries"/nixos-generation-[0-9]*+*.conf; do
  name=${counted##*/}
  plain=${name%%+*}.conf # the name the installer writes for the same generation
  gen=${name#nixos-generation-}
  gen=${gen%%[-+]*} # generation number: what is left of the first '-' or '+'
  if [ ! -e "/nix/var/nix/profiles/system-${gen}-link" ]; then
    rm -f "$counted"
  elif [ -e "$entries/$plain" ]; then
    rm -f "$entries/$plain"
  fi
done

default=$(sed -n 's/^default //p' "$BOOT_DIR/loader/loader.conf")
# No default entry or the generation is already running (rollback, re-install): nothing to try, so no counter.
if [ -z "$default" ] || [ "$toplevel" = "$booted" ]; then
  exit 0
fi

base=${default%.conf}
if [ -e "$entries/$default" ]; then
  mv "$entries/$default" "$entries/${base}+${BOOT_TRIES}.conf"
fi
