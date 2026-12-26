#!/usr/bin/env nix
#! nix shell nixpkgs#bash nixpkgs#coreutils nixpkgs#rage nixpkgs#systemd --command bash

# Store the host private key, with which the host decrypts its secrets at boot. Reads the age private key from stdin.
#
# Environment:
#   HOST_KEY_FILE  where to store it
#   HOST_KEY_TPM   1 seals it to the TPM of this machine, 0 stores it as it is
umask 077
new="$HOST_KEY_FILE.new"
trap 'rm --force "$new"' EXIT
install --directory --mode=0700 "$(dirname "$HOST_KEY_FILE")"
# NOTE; rage-keygen refuses a truncated key, so a lost connection keeps the stored one. Reading the sealed key back also
# proves that this TPM opens it.
if [ "$HOST_KEY_TPM" = 1 ]; then
  systemd-creds encrypt --with-key=tpm2 --name=host-key - "$new"
  systemd-creds decrypt --name=host-key "$new" - | rage-keygen -y >/dev/null # -y: derive the public key
else
  cat >"$new"
  rage-keygen -y "$new" >/dev/null
fi
chmod 0400 "$new"
mv --force "$new" "$HOST_KEY_FILE"
