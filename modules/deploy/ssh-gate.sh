# Forced command for the controller's SSH key. Only these verbs exist:
#   nix-daemon --stdio        closure copy (nix copy --to ssh-ng://); signatures are enforced by the daemon
#   stage <toplevel>          install a boot entry, see deploy-stage
#   reboot                    reboot into the default entry
#   status                    deploy-status
# SSH hands the client's command line over as one string; split it into words and match whole words, never eval it.
read -r -a argv <<< "${SSH_ORIGINAL_COMMAND:-}"

case "${argv[*]:-}" in
  "nix-daemon --stdio" | "nix daemon --stdio")
    exec "$NIX_DAEMON" --stdio
    ;;
  "stage "*)
    [ "${#argv[@]}" -eq 2 ] || { echo "usage: stage <toplevel>" >&2; exit 2; }
    exec "$SUDO" "$STAGE" "${argv[1]}"
    ;;
  reboot)
    exec "$SUDO" "$REBOOT"
    ;;
  status)
    exec "$STATUS"
    ;;
  *)
    echo "denied" >&2
    exit 1
    ;;
esac
