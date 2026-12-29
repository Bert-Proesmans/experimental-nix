# Signs the word in $1, seen or bye, with the ssh host key and sends it to the gate.
at=${EPOCHREALTIME/[.,]/} # microseconds
signature=$(
  printf '%s %s %s' "$1" "$HOST" "$at" |
    ssh-keygen -Y sign -q -f "$CREDENTIALS_DIRECTORY/host-key" -n unlock-gate |
    sed '/^-----/d' | tr --delete '\n'
)
curl --silent --show-error --fail --max-time 5 --request POST "$GATE/$1/$HOST/$at/$signature"
