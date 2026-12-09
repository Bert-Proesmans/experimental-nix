{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.proesmans.unlock;
  self = config.proesmans.hosts.${config.proesmans.host};

  # tangd runs as a DynamicUser, so its StateDirectory is really below /var/lib/private.
  tangDirectory = "/var/lib/private/tang";

  answersMdns = lib.hasSuffix ".local" self.address;

  # Makes the keys of tangd if there are none, and prints the thumbprint of the signing key, which clients pin. Safe to
  # repeat. deploy.nu runs it in the installer (nixos-enter into /mnt, before first boot, so the thumbprint is known before
  # the host serves anything) and on a running host.
  # REF; https://github.com/latchset/tang. Tang stores nothing per client, so there is no key database to distribute.
  tangArm = pkgs.writeShellApplication {
    name = "tang-arm";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jose
    ];
    text = ''
      directory=${tangDirectory}
      mkdir --parents "$directory"
      chmod 0700 "$(dirname "$directory")" "$directory"
      shopt -s nullglob
      keys=("$directory"/*.jwk)
      if [ ''${#keys[@]} -eq 0 ]; then
        ${config.services.tang.package}/libexec/tangd-keygen "$directory" >&2
        keys=("$directory"/*.jwk)
      fi
      # Only the signing key can verify; a hidden key (rotated out) starts with a dot and is not matched.
      for key in "''${keys[@]}"; do
        if jose jwk use --input "$key" --required --use verify --output /dev/null 2>/dev/null; then
          jose jwk thp --input "$key" --algorithm S256
        fi
      done
    '';
  };
in
{
  options.proesmans.unlock.allow = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ "fe80::/10" ];
    description = ''
      The networks that may talk to tangd (IPAddressAllow of its socket) on every tang server, on top of loopback: by default
      the link only. A tang server answers anyone who can reach it and holds the JWE or token of a client, so each server
      widens this with the networks its clients come from, the `allow` of its tang fact.
    '';
  };

  config = lib.mkIf (self.services ? tang) {
    assertions = [
      {
        assertion = !answersMdns || self.address == "${self.hostname}.local";
        message = "proesmans.unlock: ${self.hostname} has the mDNS address ${self.address}, but resolved answers for its host name only: ${self.hostname}.local.";
      }
    ];

    proesmans.unlock.mdns = lib.mkIf answersMdns true;

    services.tang = {
      enable = true;
      listenStream = [ (toString self.services.tang.port) ];
      ipAddressAllow = [
        "127.0.0.0/8"
        "::1/128"
      ]
      ++ cfg.allow
      ++ self.services.tang.allow;
    };
    # The port itself is opened by modules/hosts, from the exposure of the fact.
    proesmans.deployUser.helpers = [ tangArm ];
  };
}
