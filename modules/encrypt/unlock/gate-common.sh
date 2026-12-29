# Shared by gate.sh and gate-presence.sh.
{
  read -r token
  read -r channel
  read -r approver
} < "$CREDENTIALS_DIRECTORY/discord-unlock-bot" || true # The last line has no newline

discord() {
  curl --silent --fail --max-time 10 \
    --user-agent "DiscordBot (https://github.com/Bert-Proesmans/experimental-nix, 1)" \
    --header @<(printf 'Authorization: Bot %s' "$token") \
    "$API/channels/$channel/messages$1" "${@:2}"
}

# Send a message to the approver and print its id.
post() { # <text> <what makes this message unique>
  # Discord answers a repeated nonce with the first message, so a call that timed out does not make a second one.
  nonce=$(echo "$2 $((EPOCHSECONDS / 300))" | sha256sum | cut --characters=1-25)
  jq --null-input --arg user "$approver" --arg nonce "$nonce" --arg text "$1" \
    '{ content: "<@\($user)> \($text)", nonce: $nonce, enforce_nonce: true, allowed_mentions: { users: [$user] } }' |
    discord "" --json @- | jq --exit-status --raw-output .id
}

# What the gate knows of a host, in words. Discord shows <t:..:f> as the local time of the reader.
last_seen() { # <key directory of the host>
  case "$(cat "$1/report" 2> /dev/null)" in
    *" seen") shutdown="it did not report a shutdown" ;;
    *" bye") shutdown="shut down normally" ;;
    *)
      echo "It never reported."
      return
      ;;
  esac
  echo "Last seen <t:$(date --reference "$1/report" +%s):f>, $shutdown."
  since=$STATE_DIRECTORY/open/since
  if [ "$since" -nt "$1/report" ]; then
    echo "The gate heard nothing until <t:$(date --reference "$since" +%s):f>, so this can be out of date."
  fi
}
