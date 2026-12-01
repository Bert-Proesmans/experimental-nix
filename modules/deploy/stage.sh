# Usage: deploy-stage <toplevel>   (root)
# Install <toplevel> as a counted boot entry and record it as pending. Never activates it live.
toplevel=${1:?usage: deploy-stage <toplevel>}

# Runs as root through sudo with an argument chosen by the caller: accept nothing but a system toplevel in the store.
if ! [[ $toplevel =~ ^/nix/store/[0-9a-z]{32}-nixos-system-[A-Za-z0-9._+-]+$ ]]; then
  echo "not a system toplevel store path: $toplevel" >&2
  exit 2
fi
nix-store --check-validity "$toplevel"
[ -x "$toplevel/bin/switch-to-configuration" ] || { echo "no switch-to-configuration in $toplevel" >&2; exit 2; }

if [ "$(realpath /run/current-system)" = "$toplevel" ]; then
  echo "already running $toplevel"
  rm -f "$DEPLOY_STATE/pending"
  exit 0
fi

# Make it a new generation of the system profile; the boot entries are generated from the profile.
nix-env --profile /nix/var/nix/profiles/system --set "$toplevel"
# `boot` writes the entries and makes this the default one, but does not change the running system. Our
# deploy-bootcount hook (extraInstallCommands) then arms the boot counter on it.
"$toplevel/bin/switch-to-configuration" boot

rm -f "$DEPLOY_STATE/failed"
printf '%s\n' "$toplevel" > "$DEPLOY_STATE/pending"
"$DEPLOY_NOTIFY" "staged $toplevel"
