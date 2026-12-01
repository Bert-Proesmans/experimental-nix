# Usage: deploy-status
# key=value lines describing the deploy state of this host.
# First line of a file, empty when it does not exist.
first() { [ -r "$1" ] && head -n1 "$1" || true; }

echo "current=$(realpath /run/current-system)"
echo "booted=$(realpath /run/booted-system)"
echo "pending=$(first "$DEPLOY_STATE/pending")"
echo "failed=$(first "$DEPLOY_STATE/failed")"
echo "blessed=$(first "$DEPLOY_STATE/blessed")"
echo "blessed_at=$([ -r "$DEPLOY_STATE/blessed" ] && sed -n 2p "$DEPLOY_STATE/blessed" || true)"
echo "failed_units=$(systemctl list-units --state=failed --plain --no-legend --no-pager | wc -l)"
echo "now=$(date +%s)"
