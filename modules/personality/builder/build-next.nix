{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  name = "build-next";
  cfg = config.services.${name};
  script = pkgs.writeNushellApplication {
    inherit name;
    runtimeInputs = [
      config.nix.package
      pkgs.gnutar
      pkgs.gzip
    ];
    text = builtins.readFile ./build-next.nu;
  };
in
{
  options.services.${name} = {
    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "--dryrun" ];
      description = "Extra command line arguments appended to the invocation of the build script.";
    };

    notify.enable = lib.mkEnableOption ''
      a message on the log channel of `services.notify` after the next branch is built, but not when there was nothing
      new to build
    '';
  };

  config = {
    assertions = [
      {
        assertion = cfg.notify.enable -> config.services.notify.enable;
        message = "services.build-next.notify.enable requires services.notify.enable";
      }
    ];

    users.groups.${name} = { };
    users.users.${name} = {
      isSystemUser = true;
      group = config.users.groups.${name}.name;
      # systemd exports this as $HOME to services running as the user; nix keeps its fetch cache below it.
      home = "/var/cache/${name}";
    };

    systemd.services.${name} = {
      description = "Build the next branch";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      # Creates and enables the matching timer
      startAt = "hourly";
      # %N: the name of this unit, so the report says what it is about.
      onSuccess = lib.optional cfg.notify.enable "notify-log@%N.service";
      confinement = {
        enable = true;
        binSh = null;
      };
      serviceConfig = {
        Type = "oneshot";
        User = config.users.users.${name}.name;
        Group = config.users.groups.${name}.name;
        StateDirectory = name; # $STATE_DIRECTORY
        CacheDirectory = name; # $CACHE_DIRECTORY
        ExecStart = utils.escapeSystemdExecArgs (
          [
            (lib.getExe script)
            "--repository"
            "Bert-Proesmans/experimental-nix"
            "--branch"
            "next"
          ]
          ++ cfg.extraArgs
        );
        # The script exits with 3 when the tree was built before. That is a successful run that has nothing to report.
        SuccessExitStatus = 3;
        TimeoutStartSec = "4h";

        # The builds are done by the nix daemon. This unit evaluates, talks to the daemon and to the network, and writes
        # its own state and cache directories, as its own user.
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
        RestrictAddressFamilies = [
          "AF_UNIX" # the nix daemon
          "AF_INET"
          "AF_INET6"
        ];
        # The unit runs in a chroot with the closure of the script (see confinement). It opts in to: the store, because
        # evaluation reads what the daemon fetched; the nix daemon; the configuration of nix; and what it takes to
        # resolve names and to verify certificates. The state and cache directories are the unit's own.
        BindReadOnlyPaths = [
          "/nix/store"
          "/nix/var/nix/daemon-socket"
          "/etc/nix"
          "/etc/resolv.conf"
          "/etc/hosts"
          "/etc/nsswitch.conf"
          "/etc/ssl/certs/ca-certificates.crt"
        ];
      };
    };

    # Run a missed trigger after the machine turns on.
    systemd.timers.${name}.timerConfig.Persistent = true;
  };
}
