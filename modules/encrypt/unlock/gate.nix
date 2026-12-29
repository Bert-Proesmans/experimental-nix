{
  config,
  lib,
  pkgs,
  ...
}:
let
  self = config.proesmans.facts.self;
  stateRoot = config.proesmans.ephemeral.stateRoot;

  gateState = "/var/lib/unlock-gate";
  gateUser = config.users.users.unlock-gate;
  tangd = "${config.services.tang.package}/libexec";

  # The ssh host key of each host, by which the gate knows whose report it reads.
  signers = pkgs.writeText "unlock-gate-signers" (
    lib.concatStrings (
      lib.mapAttrsToList (
        name: host:
        lib.concatMapStrings (key: "${name} ${key}\n") (
          lib.filter (lib.hasPrefix "ssh-ed25519 ") host.sshHostPublicKeys
        )
      ) config.proesmans.facts.hosts
    )
  );
  common = builtins.readFile ./gate-common.sh;

  gateArm = pkgs.writeNushellApplication {
    name = "unlock-gate-arm";
    runtimeInputs = [
      pkgs.coreutils # cat install
      pkgs.util-linux # setpriv
    ];
    runtimeEnv = {
      GATE_KEYS_DIRECTORY = "${gateState}/keys";
      GATE_USER = gateUser.name;
      TANGD = "${tangd}/tangd";
      TANGD_KEYGEN = "${tangd}/tangd-keygen";
    };
    text = builtins.readFile ./gate-arm.nu;
  };
in
{
  config = lib.mkIf (self.services ? unlock-gate) (
    lib.mkMerge [
      {
        proesmans.secrets.discord-unlock-bot.rotate = "Discord Developer Portal, the application of the unlock bot: Bot > Reset Token. The value has three lines: the token, the id of the channel, the id of the user who approves";

        users.users.unlock-gate = {
          isSystemUser = true;
          group = config.users.groups.unlock-gate.name;
        };
        users.groups.unlock-gate = { };

        # keys/<host> has the tang keys that open <host> and its last report, open/ the requests that wait for an answer.
        #
        # Lock a stolen host for good, so only its recovery passphrase opens it, with;
        # ssh <address of the gate> sudo rm --recursive /var/lib/unlock-gate/keys/<host>
        systemd.tmpfiles.settings.unlock-gate =
          lib.genAttrs
            [
              gateState
              "${gateState}/keys"
              "${gateState}/open"
            ]
            (_: {
              d = {
                user = gateUser.name;
                inherit (gateUser) group;
                mode = "0700";
              };
            });

        systemd.sockets.unlock-gate = {
          description = "Unlock gate";
          wantedBy = [ "sockets.target" ];
          socketConfig = {
            # SEEALSO; modules/facts opens this port in the firewall, from the exposure of the fact.
            # NOTE; IPv4 only, so a host always asks from the same form of address.
            ListenStream = "0.0.0.0:${toString self.services.unlock-gate.port}";
            Accept = true;
            MaxConnections = 32;
            MaxConnectionsPerSource = 4;
            # ERROR; Systemd stops the socket for good when a flood of connections hits the trigger limit!
            # Disable the limit.
            TriggerLimitIntervalSec = 0;
          };
        };

        systemd.services."unlock-gate@" = {
          description = "Open the disks of a host after an approval on Discord";
          secrets = [ config.proesmans.secrets.discord-unlock-bot.name ];
          path = [
            pkgs.curl
            pkgs.gawk
            pkgs.getent
            pkgs.jq
            pkgs.openssh # ssh-keygen
            pkgs.util-linux # flock
          ];
          environment = {
            API = "https://discord.com/api/v10";
            SIGNERS = signers;
            TANGD = "${tangd}/tangd";
            WAIT = "5"; # seconds
          };
          enableStrictShellChecks = true;
          script = common + builtins.readFile ./gate.sh;
          serviceConfig = {
            User = gateUser.name;
            StateDirectory = baseNameOf gateState;
            StateDirectoryMode = "0700";
            StandardInput = "socket";
            StandardOutput = "socket";
            StandardError = "journal";
            RuntimeMaxSec = 120;
          };
          # A client that hangs up fails its instance, and systemd keeps failed units.
          unitConfig.CollectMode = "inactive-or-failed";
        };

        systemd.services.unlock-gate-presence = {
          description = "Tell on Discord when a host disappears";
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          startAt = "minutely";
          secrets = [ config.proesmans.secrets.discord-unlock-bot.name ];
          path = [
            pkgs.curl
            pkgs.jq
          ];
          environment.API = config.systemd.services."unlock-gate@".environment.API;
          enableStrictShellChecks = true;
          script = common + builtins.readFile ./gate-presence.sh;
          serviceConfig = {
            Type = "oneshot";
            User = gateUser.name;
            StateDirectory = baseNameOf gateState;
            StateDirectoryMode = "0700";
          };
        };

        proesmans.deploy.helpers = [ gateArm ];
      }

      (lib.mkIf (stateRoot != null) {
        preservation.preserveAt.${stateRoot}.directories = [
          {
            directory = gateState;
            user = gateUser.name;
            inherit (gateUser) group;
            mode = "0700";
          }
        ];
      })
    ]
  );
}
