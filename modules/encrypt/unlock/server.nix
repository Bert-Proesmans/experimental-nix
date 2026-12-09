{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.proesmans.encrypt.unlock;
  self = config.proesmans.facts.self;
  stateRoot = config.proesmans.ephemeral.stateRoot;

  answersMdns = lib.hasSuffix ".local" self.services.tang.host;

  # The StateDirectory= of tangd, relative to /var/lib. tangd is a DynamicUser service: systemd keeps its state below
  # /var/lib/private and links /var/lib/tang to it.
  tangService = config.systemd.services."tangd@".serviceConfig;
  tangState =
    assert tangService.StateDirectory == "tang" && tangService.DynamicUser;
    "tang";

  # deploy.nu runs it in the installer, so the thumbprint is known before the host serves anything, and on a running host.
  # SEEALSO; ./tang-arm.nu
  #
  # NOTE; Tang stores nothing per client, so there is no key database to distribute.
  # REF; https://github.com/latchset/tang
  tangArm = pkgs.writeNushellApplication {
    name = "tang-arm";
    runtimeInputs = [
      pkgs.coreutils # install
      pkgs.jose
    ];
    runtimeEnv = {
      TANG_DIRECTORY = "/var/lib/${tangState}";
      TANGD_KEYGEN = "${config.services.tang.package}/libexec/tangd-keygen";
    };
    text = builtins.readFile ./tang-arm.nu;
  };
in
{
  options.proesmans.encrypt.unlock.allow = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ "fe80::/10" ];
    description = ''
      Networks that may reach tangd on every tang server (IPAddressAllow of its socket), on top of loopback; by default
      link-local only. Tang answers anyone who reaches it with the JWE of a client, so each server adds only the networks
      of its clients: the `allow` of its tang fact.
    '';
  };

  config = lib.mkIf (self.services ? tang) (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = !answersMdns || self.services.tang.host == "${self.hostname}.local";
            message = "proesmans.encrypt.unlock: ${self.hostname} serves tang at the mDNS name ${self.services.tang.host}, but resolved answers for its host name only: ${self.hostname}.local.";
          }
          {
            assertion = self.services.tang.exposure == "lan";
            message = "proesmans.encrypt.unlock: ${self.hostname} serves tang with exposure ${self.services.tang.exposure}: the firewall keeps its peers out, set it to lan.";
          }
        ];

        proesmans.encrypt.unlock.mdns = lib.mkIf answersMdns true;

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
        # SEEALSO; modules/facts opens the port itself, from the exposure of the fact.
        proesmans.deploy.helpers = [ tangArm ];
      }

      (lib.mkIf (stateRoot != null) {
        # NOTE; systemd keeps /var/lib/private at 0700: no service looks into the state of another.
        preservation.preserveAt.${stateRoot}.directories = [
          {
            directory = "/var/lib/private/${tangState}";
            mode = tangService.StateDirectoryMode;
            configureParent = true;
            parent.mode = "0700";
          }
        ];
        # The link systemd makes at service start, made earlier so tang-arm can write the keys; systemd accepts it.
        systemd.tmpfiles.settings.tang-state."/var/lib/${tangState}".L.argument = "private/${tangState}";
      })
    ]
  );
}
