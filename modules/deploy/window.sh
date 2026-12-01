# Reboot when a staged generation is waiting; otherwise do nothing.
[ -r "$DEPLOY_STATE/pending" ] || exit 0
pending=$(head -n1 "$DEPLOY_STATE/pending")

if [ "$(realpath /run/current-system)" = "$pending" ]; then
  exit 0
fi

"$DEPLOY_NOTIFY" "maintenance window: rebooting into $pending"
systemctl reboot
