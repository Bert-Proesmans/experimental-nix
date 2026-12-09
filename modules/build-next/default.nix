{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  name = "build-next";
  script = pkgs.writeNushellApplication {
    inherit name;
    runtimeInputs = [
      config.nix.package # nix-build
      pkgs.gnutar
      pkgs.gzip # gzip, for tar --gzip
    ];
    text = builtins.readFile ./build-next.nu;
  };
in
{
  options.proesmans.services.${name}.enable =
    lib.mkEnableOption "building the next branch every hour";

  config = lib.mkIf config.proesmans.services.${name}.enable {
    users.groups.${name} = { };
    users.users.${name} = {
      isSystemUser = true;
      group = config.users.groups.${name}.name;
      # NOTE; systemd exports this as $HOME to services running as the user; nix keeps its fetch cache below it.
      home = "/var/cache/${name}";
    };

    systemd.services.${name} = {
      description = "Build the next branch";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      notify = {
        success = "log";
        failure = "alert";
      };
      startAt = "hourly";
      serviceConfig = {
        Type = "oneshot";
        User = config.users.users.${name}.name;
        Group = config.users.groups.${name}.name;
        StateDirectory = name; # $STATE_DIRECTORY
        CacheDirectory = name; # $CACHE_DIRECTORY
        ExecStart = utils.escapeSystemdExecArgs [
          (lib.getExe script)
          "--repository"
          "Bert-Proesmans/experimental-nix"
          "--branch"
          "next"
        ];
        TimeoutStartSec = "4h";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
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
        SystemCallFilter = [ "@system-service" ];
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
      };
    };

    systemd.timers.${name}.timerConfig.Persistent = true; # Run a missed trigger after the machine turns on
  };
}
