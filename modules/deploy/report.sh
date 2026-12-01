# Compare what was staged with what runs; tell the operator. Runs on every boot, also after a fallback.
[ -r "$DEPLOY_STATE/pending" ] || exit 0
pending=$(head -n1 "$DEPLOY_STATE/pending")
current=$(realpath /run/current-system)

if [ "$pending" = "$current" ]; then
  if [ -r "$DEPLOY_STATE/blessed" ] && [ "$(head -n1 "$DEPLOY_STATE/blessed")" = "$current" ]; then
    rm -f "$DEPLOY_STATE/pending"
    "$DEPLOY_NOTIFY" "booted $current, health gate passed"
  else
    "$DEPLOY_NOTIFY" "running $current but the health gate did not pass and there is no fallback"
  fi
else
  mv "$DEPLOY_STATE/pending" "$DEPLOY_STATE/failed"
  "$DEPLOY_NOTIFY" "ROLLED BACK: $pending did not come up healthy, running $current"
fi
