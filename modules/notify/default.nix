# Notifications to Discord, on two channels: `log` for normal operations and `alert` for the unexpected.
#
# Producers run `notify <log|alert> <message>` (package: `services.notify.package`), or let a unit report its outcome
# with `onSuccess`/`onFailure = [ "notify-<channel>@%N.service" ]`. Systemd does the plumbing:
#
#   notify.socket          accepts a connection per message and starts
#   notify@.service        which validates the message and stores it in the spool, after which
#   notify-drain.path      sees that the spool is not empty and starts
#   notify-drain.service   which posts the messages to Discord. It fails when Discord does not accept a message for now,
#                          and is restarted until it succeeds.
#
# Only members of the group `notify` can connect to the socket, and nobody but root can read the spool or the webhooks.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.notify;
  socket = "/run/notify.sock";
  spool = "/var/spool/notify";
  channels = [
    "alert"
    "log"
  ];

  notify = pkgs.writeShellApplication {
    name = "notify";
    runtimeInputs = [
      pkgs.socat
      pkgs.gnugrep
    ];
    # The message is sent as is: first line the channel, the rest the message. The reply is `ok` once it is stored.
    text = ''
      printf '%s\n%s' "$1" "$2" | socat -t 5 - UNIX-CONNECT:${socket} | grep -x ok > /dev/null
    '';
  };

  ingress = pkgs.writeNushellApplication {
    name = "notify-ingress";
    runtimeInputs = [ pkgs.coreutils ];
    runtimeEnv.NOTIFY_SPOOL = spool;
    text = builtins.readFile ./ingress.nu;
  };

  drain = pkgs.writeNushellApplication {
    name = "notify-drain";
    runtimeEnv.NOTIFY_SPOOL = spool;
    text = builtins.readFile ./drain.nu;
  };

  # Reports the outcome of the unit that started it, as the instance of the template, to the channel.
  report = pkgs.writeNushellApplication {
    name = "notify-report";
    runtimeInputs = [
      cfg.package
      pkgs.systemd
    ];
    text = builtins.readFile ./report.nu;
  };

  # What every unit of the module has in common: no privileges, and no view of the system. The units run in a chroot
  # that holds the closure of their program (`confinement`), plus the paths that each unit opts in to. That chroot is
  # read-only, with private /tmp, /dev, /proc and /sys. Root with an empty capability set can still use what it owns,
  # which is the spool.
  hardening = {
    CapabilityBoundingSet = "";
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
    SystemCallFilter = [ "@system-service" ];
  };

  # None of the programs runs a shell.
  confinement = {
    enable = true;
    binSh = null;
  };

  webhookOption =
    channel:
    lib.mkOption {
      type = lib.types.pathWith {
        absolute = true;
        inStore = false;
      };
      example = "/run/secrets/discord-${channel}-webhook";
      description = ''
        Absolute path of a file that contains the URL of the Discord webhook of the ${channel} channel (the URL alone,
        a trailing newline is ignored). A webhook posts to one Discord channel, so both channels have their own.

        The URL grants anyone who knows it the right to post to the channel, so it is a secret. It must not be in the
        nix store: the file has to be provisioned out of band, readable by root only. systemd copies it into a private
        credentials directory of the delivery service. This file is a candidate for a secrets management solution.
      '';
    };
in
{
  options.services.notify = {
    enable = lib.mkEnableOption "the notification socket and the delivery of its messages to Discord";

    discord = lib.genAttrs channels (channel: {
      webhookUrlFile = webhookOption channel;
    });

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = notify;
      defaultText = lib.literalMD "the `notify` command";
      description = "The command that sends a message: `notify <log|alert> <message>`. The caller must be in the group `notify`.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.notify = { };

    systemd.tmpfiles.settings.notify = lib.genAttrs ([ spool ] ++ map (channel: "${spool}/${channel}") channels) (_: {
      d.mode = "0700";
    });

    systemd.sockets.notify = {
      wantedBy = [ "sockets.target" ];
      listenStreams = [ socket ];
      socketConfig = {
        SocketUser = "root";
        SocketGroup = config.users.groups.notify.name;
        SocketMode = "0660";
        Accept = true;
        MaxConnections = 16;
      };
    };

    systemd.services = {
      "notify@" = {
        description = "Store a notification";
        inherit confinement;
        serviceConfig = hardening // {
          StandardInput = "socket";
          StandardOutput = "socket";
          # Not the connection: the reason for a rejection is for the journal.
          StandardError = "journal";
          ExecStart = lib.getExe ingress;
          # A connection that does not deliver its message is not waited for.
          RuntimeMaxSec = 10;
          # The connection is inherited, so the only opt-ins are the channel directories.
          PrivateNetwork = true;
          RestrictAddressFamilies = "AF_UNIX";
          BindPaths = map (channel: "${spool}/${channel}") channels;
          ReadWritePaths = map (channel: "${spool}/${channel}") channels;
        };
      };

      notify-drain = {
        description = "Deliver notifications to Discord";
        inherit confinement;
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig = hardening // {
          Type = "oneshot";
          ExecStart = lib.getExe drain;
          LoadCredential = map (channel: "${channel}:${cfg.discord.${channel}.webhookUrlFile}") channels;
          Restart = "on-failure";
          RestartSec = "1min";
          # Every request has a timeout; this only guarantees that a run ends.
          TimeoutStartSec = "5min";
          # The spool, and what it takes to resolve discord.com and to verify the certificate. The credentials are
          # provided by the unit itself.
          BindPaths = [ spool ];
          ReadWritePaths = [ spool ];
          BindReadOnlyPaths = [
            "/etc/resolv.conf"
            "/etc/hosts"
            "/etc/nsswitch.conf"
            "/etc/ssl/certs/ca-certificates.crt"
          ];
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_UNIX" # name resolution
          ];
        };
      };
    }
    // lib.genAttrs' channels (channel: {
      name = "notify-${channel}@";
      value = {
        description = "Report the outcome of %i to the ${channel} channel";
        inherit confinement;
        serviceConfig = hardening // {
          Type = "oneshot";
          ExecStart = "${lib.getExe report} ${channel}";
          # Reads the journal and talks to the socket, nothing else.
          PrivateNetwork = true;
          RestrictAddressFamilies = "AF_UNIX";
          BindReadOnlyPaths = [
            "-/var/log/journal"
            "-/run/log/journal"
            "/etc/machine-id"
            socket
          ];
        };
      };
    });

    systemd.paths.notify-drain = {
      wantedBy = [ "multi-user.target" ];
      pathConfig.DirectoryNotEmpty = map (channel: "${spool}/${channel}") channels;
    };
  };
}
