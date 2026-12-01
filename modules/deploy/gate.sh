# Runs on every boot before boot-complete.target. Passing is what makes systemd-bless-boot keep the entry.
# Failing reboots, but only while a fallback exists: a counted boot with a plain (known good) entry available.
current=$(realpath /run/current-system)
reasons=()

check() {
  reasons=()

  local failed
  failed=$(systemctl list-units --state=failed --plain --no-legend --no-pager | awk '{print $1}' | grep -v '^deploy-' || true)
  [ -z "$failed" ] || reasons+=("failed units: $(echo "$failed" | tr '\n' ' ')")

  ss -Hltn "sport = :$SSH_PORT" | grep -q . || reasons+=("nothing listens on tcp/$SSH_PORT")

  if [ "$REQUIRE_TAILSCALE" = 1 ]; then
    tailscale ip -4 2>/dev/null | grep -q . || reasons+=("no tailnet address")
  fi

  [ "${#reasons[@]}" -eq 0 ]
}

# Do not judge before the boot transaction settled.
deadline=$((SECONDS + GATE_TIMEOUT))
until systemctl is-active --quiet multi-user.target; do
  [ "$SECONDS" -lt "$deadline" ] || break
  sleep 2
done

# systemd-boot sets this EFI variable only when it booted an entry that has a boot counter (a staged generation).
# systemd-bless-boot keys off the same variable.
on_trial_boot() { [ -e /sys/firmware/efi/efivars/LoaderBootCountPath-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f ]; }

# A plain `nixos-generation-N.conf` (no `+tries` suffix) is a generation that was blessed before: a place to fall back to.
has_fallback_entry() {
  local f
  for f in "$BOOT_DIR"/loader/entries/nixos-generation-[0-9]*.conf; do
    [ -e "$f" ] || continue # the glob stays literal when nothing matches
    case "$f" in *+*) ;; *) return 0 ;; esac
  done
  return 1
}

until check; do
  [ "$SECONDS" -lt "$deadline" ] && { sleep 5; continue; }

  "$DEPLOY_NOTIFY" "health gate failed on $current: ${reasons[*]}"

  # Rebooting only helps when the boot counter then leads somewhere else. Without a fallback (first install) or on a
  # blessed boot it would loop forever, so stay up and keep the host reachable.
  if on_trial_boot && has_fallback_entry; then
    echo "rebooting, the boot counter leads back to the previous generation" >&2
    systemctl reboot
  else
    echo "not rebooting: no trial boot or no fallback entry" >&2
  fi
  exit 1
done

printf '%s\n%s\n' "$current" "$(date +%s)" > "$DEPLOY_STATE/blessed"
