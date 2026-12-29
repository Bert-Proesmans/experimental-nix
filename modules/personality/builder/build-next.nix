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
    after = [
      "network-online.target"
      # The build starts after modules/health judged the boot, because a failed build says nothing about this host.
      "boot-complete.target"
    ];
    onSuccess = [ "notify-log@%n.service" ];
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
      # NOTE; nix-build evaluates ci.nix in this unit, outside the cgroup of the nix-daemon that runs the builds.
      #
      # WARN; Assumes these limits fit; they are not measured. Check using;
      # systemctl show build-next --property=MemoryPeak
      MemoryHigh = "40%"; # of physical RAM
      MemoryMax = "50%"; # of physical RAM
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      UMask = "0077";
      # HELP; Leave ProcSubset at its default, because the garbage collector of nix counts the processors in /proc/stat.
      # Without that file it logs a warning and assumes a single processor.
      ProtectProc = "invisible";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      RestrictNamespaces = true;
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
}
