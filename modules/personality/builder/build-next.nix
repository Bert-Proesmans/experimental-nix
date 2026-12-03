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
  options.services.${name}.extraArgs = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "--dryrun" ];
    description = "Extra command line arguments appended to the invocation of the build script.";
  };

  config = {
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
        TimeoutStartSec = "4h";
      };
    };

    # Run a missed trigger after the machine turns on.
    systemd.timers.${name}.timerConfig.Persistent = true;
  };
}
