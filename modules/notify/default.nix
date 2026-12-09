{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.proesmans.services.notify;
  stateRoot = config.proesmans.ephemeral.stateRoot;
  stateDirectory = "notify"; # /var/lib/notify, holds the journal cursor

  drain = pkgs.writeNushellApplication {
    name = "notify-drain";
    runtimeInputs = [ config.systemd.package ]; # journalctl
    text = builtins.readFile ./drain.nu;
  };

  # { success = { "<unit>" = "<channel>"; }; failure = { … }; }, from systemd.services.<name>.notify.
  outcomes = lib.genAttrs [ "success" "failure" ] (
    outcome:
    lib.mapAttrs' (name: service: lib.nameValuePair "${name}.service" service.notify.${outcome}) (
      lib.filterAttrs (_: service: service.notify.${outcome} != null) config.systemd.services
    )
  );

  channel =
    description:
    lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "log"
          "alert"
        ]
      );
      default = null;
      inherit description;
    };
in
{
  options.systemd.services = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options.notify = {
          success = channel ''
            Channel that gets told when this service succeeds. A success is silent unless the run has something to say.

            To say something, print a line that starts with `<5>`, e.g. `echo "<5>built 3 trees"`. systemd reads the
            `<5>` as the importance of the line (0 is loudest, 7 is quietest; 5 is "notice") and strips it. The last
            line at notice or louder (`<0>` to `<5>`) is the message. Plain lines count as 6 (info) and are not enough.
          '';
          failure = channel "Channel that reports a failure of this service, with the last line that the run logged.";
        };
      }
    );
  };

  options.proesmans.services.notify = {
    enable = lib.mkEnableOption "the delivery to Discord of the outcomes that `systemd.services.<name>.notify` selects";

    discord.log.webhookUrlCredential = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_-]+";
      example = lib.literalExpression "config.proesmans.secrets.discord-log-webhook.name";
      description = ''
        The proesmans.secrets entry (a credential) with the Discord webhook URL of the log channel; notify-drain loads
        it. The URL is a secret: it never reaches the nix store.
      '';
    };

    discord.alert.webhookUrlCredential = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_-]+";
      example = lib.literalExpression "config.proesmans.secrets.discord-alert-webhook.name";
      description = "As `discord.log.webhookUrlCredential`, for the alert channel.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions =
      let
        templates = lib.filter (lib.hasSuffix "@.service") (
          lib.concatMap lib.attrNames (lib.attrValues outcomes)
        );
        # NOTE; PID 1 logs a success at info. If the log level is quieter, that line is dropped and no success is ever
        # reported. Unset means info. `systemd.log_level=` on the kernel command line overrides LogLevel=.
        logsInfo =
          level:
          level == null
          || lib.elem (toString level) [
            "info"
            "6"
            "debug"
            "7"
          ];
        managerLevel = config.systemd.settings.Manager.LogLevel or null;
        storeLevel = config.services.journald.settings.Journal.MaxLevelStore or null;
        kernelLevels = map (lib.removePrefix "systemd.log_level=") (
          lib.filter (lib.hasPrefix "systemd.log_level=") config.boot.kernelParams
        );
      in
      [
        {
          assertion = templates == [ ];
          message = "systemd.services.<name>.notify on ${lib.concatStringsSep ", " templates}: PID 1 logs an outcome under the name of the instance, so a template never reports";
        }
        {
          assertion = logsInfo managerLevel && lib.all logsInfo kernelLevels;
          message = "proesmans.services.notify: PID 1 must log at info or louder (systemd.settings.Manager.LogLevel, systemd.log_level= kernel parameter), a success is logged at info";
        }
        {
          assertion = logsInfo storeLevel;
          message = "proesmans.services.notify: journald must store info entries (services.journald.settings.Journal.MaxLevelStore), a success is logged at info";
        }
      ];

    systemd.services.notify-drain = {
      description = "Deliver unit outcomes to Discord";
      # NOTE; Masked while nothing is reported: journalctl without filter follows the whole journal.
      enable = outcomes.success != { } || outcomes.failure != { };
      secrets = [
        cfg.discord.log.webhookUrlCredential
        cfg.discord.alert.webhookUrlCredential
      ];
      wantedBy = [ config.systemd.targets.multi-user.name ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      # NOTE; nushell needs $HOME; the chroot has no /etc/passwd.
      environment.HOME = "/var/empty";
      confinement = {
        enable = true;
        binSh = null; # No /bin/sh in the chroot
      };
      serviceConfig = {
        ExecStart = utils.escapeSystemdExecArgs [
          (lib.getExe drain)
          (pkgs.writeText "notify-outcomes.json" (builtins.toJSON outcomes))
          cfg.discord.log.webhookUrlCredential
          cfg.discord.alert.webhookUrlCredential
        ];
        Restart = "always";
        RestartSec = "1min";
        StateDirectory = stateDirectory;
        BindReadOnlyPaths = [
          # "-": the path may be missing.
          "-/var/log/journal" # Persistent journal
          "-/run/log/journal" # Volatile journal
          "/etc/machine-id" # Names the journal directory of this machine
          "/etc/resolv.conf"
          "/etc/hosts"
          "/etc/nsswitch.conf"
          "/etc/ssl/certs/ca-certificates.crt" # TLS to Discord
        ];
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        CapabilityBoundingSet = ""; # none
        NoNewPrivileges = true;
        UMask = "0077";
        ProtectProc = "invisible";
        ProcSubset = "pid";
        ProtectKernelLogs = true;
        ProtectClock = true;
        ProtectHostname = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
        ];
      };
    };

    # NOTE; Without the cursor, a reboot delivers again what the last 6 hours (--max-age) already delivered.
    preservation.preserveAt = lib.mkIf (stateRoot != null) {
      ${stateRoot}.directories = [ "/var/lib/${stateDirectory}" ];
    };
  };
}
