# Controller side of the rollout pipeline, meant for a dedicated builder host: follows an update branch on the git
# remote, builds and signs every host, and walks the closures through canary, approval, fleet and itself.
# See ../deploy for what happens on a target.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.rollout;
  stateDir = "/var/lib/rollout";

  configFile = pkgs.writeText "rollout.json" (
    builtins.toJSON {
      inherit (cfg)
        repoUrl
        branch
        soakHours
        canary
        fleet
        ;
      self = config.networking.hostName;
    }
  );

  rollout = pkgs.writeShellApplication {
    name = "rollout";
    # jq programs are single quoted on purpose; the ssh command is meant to expand client side.
    excludeShellChecks = [
      "SC2016"
      "SC2029"
    ];
    runtimeInputs = [
      config.nix.package
      pkgs.coreutils
      pkgs.git
      pkgs.hostname
      pkgs.jq
      pkgs.openssh
      pkgs.util-linux
    ];
    text = ''
      export ROLLOUT_CONFIG=${configFile}
      export STATE_DIR=${stateDir}
    ''
    + builtins.readFile ./rollout.sh;
  };
in
{
  options.rollout = {
    enable = lib.mkEnableOption "the rollout controller";

    repoUrl = lib.mkOption {
      type = lib.types.str;
      example = "https://github.com/owner/repo";
      description = "Git remote with the configuration. Read only; the controller never writes back.";
    };

    branch = lib.mkOption {
      type = lib.types.str;
      default = "auto-update";
      description = "Branch that the update automation pushes pin bumps to.";
    };

    schedule = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "*-*-* 18..23:00:00" ];
      description = "systemd calendar expressions for `rollout run`. Every run is idempotent, so run often while the machine is likely on.";
    };

    soakHours = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 24;
      description = "Hours the canary must be healthy before the rollout waits for approval.";
    };

    canary = lib.mkOption {
      type = lib.types.str;
      description = "Host that receives a new revision first and reboots immediately.";
    };

    fleet = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "Hosts that are staged after approval and reboot in their own maintenance window. This host is updated last.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.rollout = { };
    users.users.rollout = {
      isSystemUser = true;
      group = "rollout";
      home = stateDir;
      # deploy: read the webhook and state; wheel: sudo-rs is restricted to wheel.
      extraGroups = [
        "deploy"
        "wheel"
      ];
    };

    # Signing store paths needs a trusted user.
    nix.settings.trusted-users = [ "rollout" ];

    security.sudo-rs.extraRules = [
      {
        users = [ "rollout" ];
        commands = [
          {
            command = "/run/current-system/sw/bin/deploy-stage";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];

    environment.systemPackages = [ rollout ];

    systemd.services.rollout = {
      description = "Advance the rollout";
      path = [
        "/run/wrappers"
        "/run/current-system/sw"
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "rollout";
        Group = "rollout";
        StateDirectory = "rollout";
        ExecStart = "${lib.getExe rollout} run";
        TimeoutStartSec = "4h";
      };
    };

    systemd.timers.rollout = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.schedule;
        Persistent = true;
      };
    };
  };
}
