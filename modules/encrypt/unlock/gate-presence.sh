# Tells the approver once when a host falls silent without a normal shutdown, and once when it reports again.
cd "$STATE_DIRECTORY/open"
# Without an answer, either Discord or this machine is offline.
discord "?limit=1" > /dev/null || exit 0
# This machine was away itself: the silence of the hosts counts from now.
[ -n "$(find checked -mmin -3 2> /dev/null)" ] || touch since
touch checked

for report in ../keys/*/report; do
  [ -f "$report" ] || continue
  keys=${report%/*}
  host=${keys##*/}
  if [ -n "$(find "$report" -mmin -10)" ]; then
    [ ! -e "$keys/gone" ] || {
      post "$host is back. $(cat "$keys/gone")" "$host back" > /dev/null && rm "$keys/gone"
    } || true
  elif grep --quiet ' seen$' "$report" && [ ! -e "$keys/gone" ] && [ -z "$(find since -mmin -10)" ]; then
    text=$(last_seen "$keys")
    # NOTE; Below keys/<host>, so removing that directory forgets the host.
    post "$host is silent. $text A power cut, no internet there, or the machine is gone." "$host gone" > /dev/null &&
      echo "$text" > "$keys/gone" || true
  fi
done
