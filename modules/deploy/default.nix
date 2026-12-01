# Target side of the rollout pipeline: receive a signed system closure, stage it as a one-shot-with-fallback boot
# entry, health-gate the new boot, and report the outcome. See ../rollout for the controller that drives this.
#
# Lifecycle of an update on a target:
#   1. controller copies the closure (signature checked by the nix daemon), then calls `stage <toplevel>` over SSH.
#   2. deploy-stage installs the boot entry with a boot counter (`+N`); the previous generation stays the fallback.
#   3. reboot (controller-driven or by the maintenance window timer).
#   4. deploy-gate must pass before boot-complete.target; systemd-bless-boot then makes the entry permanent.
#      Gate failure reboots; when the counter is exhausted systemd-boot falls back to the previous entry.
#   5. deploy-report tells Discord whether the staged system is the running one (success) or not (rolled back).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.deploy;
  stateDir = "/var/lib/deploy";
  bootMount = config.boot.loader.efi.efiSysMountPoint;
  sshPort = toString (lib.head config.services.openssh.ports);

  mkScript =
    name: file: runtimeInputs: extraEnv:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      text = ''
        export DEPLOY_STATE=${stateDir}
        export DEPLOY_NOTIFY=${lib.getExe notify}
        ${extraEnv}
      ''
      + builtins.readFile file;
    };

  notify = pkgs.writeShellApplication {
    name = "deploy-notify";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
      pkgs.hostname
    ];
    text = ''
      export WEBHOOK_FILE=${lib.escapeShellArg cfg.webhookFile}
    ''
    + builtins.readFile ./notify.sh;
  };

  bootcount = mkScript "deploy-bootcount" ./bootcount.sh [
    pkgs.coreutils
    pkgs.gnused
  ] "export BOOT_DIR=${lib.escapeShellArg bootMount} BOOT_TRIES=${toString cfg.bootTries}";

  stage = mkScript "deploy-stage" ./stage.sh [
    pkgs.coreutils
    config.nix.package
  ] "";

  reboot = mkScript "deploy-reboot" ./reboot.sh [ pkgs.systemd ] "";

  status = mkScript "deploy-status" ./status.sh [
    pkgs.coreutils
    pkgs.systemd
  ] "";

  gate = mkScript "deploy-gate" ./gate.sh [
    pkgs.coreutils
    pkgs.gawk
    pkgs.gnugrep
    pkgs.iproute2
    pkgs.systemd
    config.services.tailscale.package
  ] ''
    export GATE_TIMEOUT=${toString cfg.health.timeout}
    export REQUIRE_TAILSCALE=${if cfg.health.requireTailscale then "1" else "0"}
    export SSH_PORT=${sshPort}
    export BOOT_DIR=${lib.escapeShellArg bootMount}
  '';

  report = mkScript "deploy-report" ./report.sh [ pkgs.coreutils ] "";

  window = mkScript "deploy-window" ./window.sh [
    pkgs.coreutils
    pkgs.systemd
  ] "";

  sshGate = pkgs.writeShellApplication {
    name = "deploy-ssh-gate";
    text = ''
      export NIX_DAEMON=${config.nix.package}/bin/nix-daemon
      export SUDO=/run/wrappers/bin/sudo
      export STAGE=/run/current-system/sw/bin/deploy-stage
      export REBOOT=/run/current-system/sw/bin/deploy-reboot
      export STATUS=${lib.getExe status}
    ''
    + builtins.readFile ./ssh-gate.sh;
  };
in
{
  options.deploy = {
    enable = lib.mkEnableOption "the rollout target agent (staged boot entries, health gate, reports)";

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

    webhookFile = lib.mkOption {
      type = lib.types.str;
      default = "${stateDir}/discord-webhook";
      description = "File containing the Discord webhook URL. Missing file disables notifications (logged to the journal).";
    };

    bootTries = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = "Boot attempts for a staged generation before systemd-boot falls back to the previous entry.";
    };

    rebootWindow = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "*-*-* 04:00:00";
      description = "systemd calendar expression; at that time a pending staged generation is booted. Null: the controller reboots.";
    };

    health = {
      requireTailscale = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Fail the gate when the host has no tailnet address. Disable while bootstrapping a host that did not join yet.";
      };
      timeout = lib.mkOption {
        type = lib.types.ints.positive;
        default = 180;
        description = "Seconds the gate waits for all checks to pass at the same time.";
      };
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
        assertion = config.boot.loader.systemd-boot.enable;
        message = "deploy requires systemd-boot (boot counting works on its loader entries).";
      }
    ];

    # --- boot counting ---
    # nixpkgs has no boot counting for systemd-boot; arm the entry of the generation being installed (see bootcount.sh).
    boot.loader.systemd-boot.extraInstallCommands = ''
      ${lib.getExe bootcount} "$1"
    '';
    # The bless service is part of the upstream unit set; it renames the booted `+N` entry to a plain one once
    # boot-complete.target is reached, and the generator pulls it in only on a counted boot.
    systemd.targets.boot-complete.wants = [ "systemd-bless-boot.service" ];

    # --- hang protection ---
    # A hung PID 1 must lead to a reset, otherwise the boot counter never advances.
    systemd.settings.Manager = {
      RuntimeWatchdogSec = lib.mkDefault "30s";
      RebootWatchdogSec = lib.mkDefault "10min";
    };

    # --- health gate and reporting ---
    systemd.services.deploy-gate = {
      description = "Health gate for the booted system generation";
      after = [ "multi-user.target" ];
      before = [ "boot-complete.target" ];
      requiredBy = [ "boot-complete.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe gate;
        # The gate itself waits up to health.timeout; this is the hard cap.
        TimeoutStartSec = cfg.health.timeout + 60;
      };
    };

    systemd.services.deploy-report = {
      description = "Report the outcome of a staged system generation";
      wantedBy = [ "multi-user.target" ];
      wants = [
        "network-online.target"
        "deploy-gate.service"
      ];
      after = [
        "network-online.target"
        "deploy-gate.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe report;
      };
    };

    # --- maintenance window ---
    systemd.services.deploy-window = lib.mkIf (cfg.rebootWindow != null) {
      description = "Reboot into a staged system generation";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe window;
      };
    };
    systemd.timers.deploy-window = lib.mkIf (cfg.rebootWindow != null) {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.rebootWindow;
        Persistent = true;
      };
    };

    systemd.tmpfiles.rules = [ "d ${stateDir} 0750 root deploy -" ];

    # --- tailscale: the controller reaches hosts over the tailnet ---
    services.tailscale = {
      enable = true;
      openFirewall = true;
    };

    # --- receiving end for the controller ---
    users.groups.deploy = { };
    users.users.deploy = {
      isSystemUser = true;
      group = "deploy";
      # sudo-rs is restricted to wheel (see common.nix); the deploy user has no password, so this grants only the rules below.
      extraGroups = [ "wheel" ];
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
      status
      notify
    ];
  };
}
