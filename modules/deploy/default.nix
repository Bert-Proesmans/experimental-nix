# Receiving end of the rollout controller (see ../rollout): accepts a signed system closure over SSH and stages it
# as a boot entry. The health agent (../health) decides after the reboot whether the generation stays.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.deploy;

  stage = pkgs.writeShellApplication {
    name = "deploy-stage";
    runtimeInputs = [
      pkgs.coreutils
      config.nix.package
    ];
    text = ''
      export HEALTH_STATE=${config.health.stateDir}
      export HEALTH_NOTIFY=/run/current-system/sw/bin/health-notify
    ''
    + builtins.readFile ./stage.sh;
  };

  reboot = pkgs.writeShellApplication {
    name = "deploy-reboot";
    runtimeInputs = [ pkgs.systemd ];
    text = builtins.readFile ./reboot.sh;
  };

  sshGate = pkgs.writeShellApplication {
    name = "deploy-ssh-gate";
    text = ''
      export NIX_DAEMON=${config.nix.package}/bin/nix-daemon
      export SUDO=/run/wrappers/bin/sudo
      export STAGE=/run/current-system/sw/bin/deploy-stage
      export REBOOT=/run/current-system/sw/bin/deploy-reboot
      export STATUS=/run/current-system/sw/bin/health-status
    ''
    + builtins.readFile ./ssh-gate.sh;
  };
in
{
  options.deploy = {
    enable = lib.mkEnableOption "receiving rollouts from the controller";

    controllerKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        SSH public keys of the rollout controller. They can only run the deploy-ssh-gate verbs:
        nix daemon stream (closure copy), stage, reboot and status.
      '';
    };

    trustedPublicKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Nix signing public keys of the controller; closures pushed to this host must be signed by one of them.";
    };
  };

  config = lib.mkIf cfg.enable {
    warnings =
      lib.optional (cfg.controllerKeys == [ ])
        "deploy.controllerKeys is empty: this host cannot receive rollouts (see `rollout show-keys` on the builder)."
      ++ lib.optional (
        cfg.trustedPublicKeys == [ ]
      ) "deploy.trustedPublicKeys is empty: closures pushed by the controller will be rejected.";

    assertions = [
      {
        assertion = config.health.enable;
        message = "deploy needs the health agent (health.enable), it decides whether a staged generation stays.";
      }
    ];

    # The controller reaches hosts over the tailnet; a host without it is unreachable after a rollout.
    services.tailscale = {
      enable = true;
      openFirewall = true;
    };
    health.requireTailscale = lib.mkDefault true;

    users.groups.deploy = { };
    users.users.deploy = {
      isSystemUser = true;
      group = "deploy";
      # wheel: sudo-rs is restricted to wheel (see common.nix), the user has no password so only the rules below apply.
      # health: read the health state for the status verb.
      extraGroups = [
        "wheel"
        "health"
      ];
      shell = pkgs.bashInteractive;
      home = "/var/empty";
      openssh.authorizedKeys.keys = map (
        k: ''restrict,command="${lib.getExe sshGate}" ${k}''
      ) cfg.controllerKeys;
    };

    security.sudo-rs.extraRules = [
      {
        users = [ "deploy" ];
        commands = [
          {
            command = "/run/current-system/sw/bin/deploy-stage";
            options = [ "NOPASSWD" ];
          }
          {
            command = "/run/current-system/sw/bin/deploy-reboot";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];

    nix.settings.trusted-public-keys = cfg.trustedPublicKeys;

    environment.systemPackages = [
      stage
      reboot
    ];
  };
}
