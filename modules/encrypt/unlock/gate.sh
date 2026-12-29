# Answers one clevis request like tangd, after the approver tapped ✅ on the Discord message about the host.
# stdin and stdout are the connection.

# WARN; Anyone on the internet gets this far. The key id in the request is what keeps strangers from sending messages.
IFS= read -r -t 10 -n 1000 request || exit 0
# A signed report of a running host, eg POST /seen/buddy/1798500000000000/<signature> HTTP/1.1
if [[ $request =~ ^POST\ /(seen|bye)/([a-z][a-z0-9-]*)/([1-9][0-9]{15})/([A-Za-z0-9+/=]+)\  ]]; then
  word=${BASH_REMATCH[1]}
  host=${BASH_REMATCH[2]}
  at=${BASH_REMATCH[3]} # microseconds
  signature=${BASH_REMATCH[4]}
  report=$STATE_DIRECTORY/keys/$host/report
  now=${EPOCHREALTIME/[.,]/}
  [ -d "$STATE_DIRECTORY/keys/$host" ] || exit 0
  last=$(grep --only-matching --max-count=1 '^[1-9][0-9]\{15\}' "$report" 2> /dev/null) || last=0
  # A report counts once and for 5 minutes, so nobody can replay it.
  ((at > last && at > now - 300000000 && at < now + 300000000)) || exit 0
  printf '%s %s %s' "$word" "$host" "$at" |
    ssh-keygen -Y verify -f "$SIGNERS" -I "$host" -n unlock-gate \
      -s <(printf -- '-----BEGIN SSH SIGNATURE-----\n%s\n-----END SSH SIGNATURE-----\n' "$signature") > /dev/null || exit 0
  echo "$at $word" > "$report"
  # The client loses the answer when unread headers are left on the connection.
  while read -r -t 5 header && [ "$header" != $'\r' ]; do :; done
  printf 'HTTP/1.1 204 No Content\r\n\r\n'
  exit 0
fi

# eg POST /rec/<thumbprint of an exchange key> HTTP/1.1
[[ $request =~ ^POST\ /rec/([A-Za-z0-9_-]{43})\  ]] || exit 0
key=("$STATE_DIRECTORY"/keys/*/"${BASH_REMATCH[1]}.jwk")
[ -f "${key[0]}" ] || exit 0

# One key directory per host, so an approval holds for one host. The address keeps two askers apart, it never decides.
keys=${key[0]%/*}
host=${keys##*/}
open=$STATE_DIRECTORY/open/$host-$REMOTE_ADDR
check="reactions/%E2%9C%85" # ✅

exec 9> "$STATE_DIRECTORY/open/$host.lock"
flock 9
# A host that was silent for 10 minutes has restarted since.
[ -z "$(find "$open" -mmin +10 2> /dev/null)" ] || rm --force "$open" "$open.ok"
# WARN; An approval older than 5 minutes is used up. Left in place, its check mark also answers the next request!
[ -z "$(find "$open.ok" -mmin +4 2> /dev/null)" ] || rm --force "$open" "$open.ok"

if [ ! -s "$open" ]; then
  network=$(getent hosts "$REMOTE_ADDR" | awk '{ print $2 }') || true
  # Information only: whatever is wrong with the report, the request goes out.
  seen=$(last_seen "$keys") || true
  # WARN; Keep the address in the second argument: another asker would get the message of the first, and its approval.
  id=$(post "$host wants to open its disks. $seen It asks from $REMOTE_ADDR (${network:-no name}). Is it standing in its house? Then tap ✅. Not sure? Do nothing, it stays closed." "$host $REMOTE_ADDR") || {
    sleep "$WAIT"
    exit 0
  }
  echo "$id" > "$open"
  discord "/$id/$check/@me" --request PUT || true
fi
touch "$open"
id=$(< "$open")

if [ ! -e "$open.ok" ]; then
  # NOTE; clevis asks again 0.5 seconds after a refusal. The wait limits it to one question to Discord per 5 seconds.
  discord "/$id/$check?limit=100" | jq --exit-status --arg user "$approver" 'any(.id == $user)' > /dev/null || {
    sleep "$WAIT"
    exit 0
  }
  touch "$open.ok"
fi
flock --unlock 9

{
  printf '%s\n' "$request"
  cat
} | "$TANGD" "$keys"
discord "/$id" --request PATCH \
  --json "{\"content\": \"$host: allowed <t:$EPOCHSECONDS:t>, tang answered $REMOTE_ADDR.\"}" > /dev/null || true
