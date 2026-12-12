#!/usr/bin/env nix
#! nix shell nixpkgs#bash nixpkgs#coreutils nixpkgs#findutils --command bash

# The names of the systemd credentials in CREDENTIAL_STORE, the directory of the credentials, one per line.
if [ -d "$CREDENTIAL_STORE" ]; then
  find "$CREDENTIAL_STORE" -mindepth 1 -maxdepth 1 -type f ! -name '*.new' -printf '%f\n' | sort
fi
