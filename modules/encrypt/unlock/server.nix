{
  config,
  lib,
  pkgs,
  ...
}:
let
  self = config.proesmans.facts.self;
  stateRoot = config.proesmans.ephemeral.stateRoot;

  tangService = config.systemd.services."tangd@".serviceConfig;
  tangState =
    assert tangService.StateDirectory == "tang" && tangService.DynamicUser;
    "tang";

  # deploy.nu runs it in the installer, so the thumbprint is known before the host serves anything, and on a running host.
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
  config = lib.mkIf (self.services ? tang) (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = self.services.tang.exposure == "lan";
            message = "proesmans.encrypt.unlock: ${self.hostname} serves tang with exposure ${self.services.tang.exposure}: the firewall keeps its peers out, set it to lan.";
          }
          {
            assertion = self.services.tang.protocol == "tcp";
            message = "proesmans.encrypt.unlock: ${self.hostname} serves tang with protocol ${self.services.tang.protocol}: tangd listens on TCP, so the firewall opens the wrong port, set it to tcp.";
          }
        ];

        services.tang = {
          enable = true;
          # SEEALSO; modules/facts opens this port in the firewall, from the exposure and protocol of the fact.
          listenStream = [ (toString self.services.tang.port) ];
          # NOTE; Tang answers anyone who reaches it with the JWE of a client: beyond loopback, only the networks of its
          # clients (allowed by the tang fact).
          ipAddressAllow = [
            "127.0.0.0/8"
            "::1/128"
          ]
          ++ self.services.tang.allow;
        };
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
