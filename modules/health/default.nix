# Health agent: a newly staged boot entry gets a boot counter, a gate decides whether the boot was healthy, and the
# outcome is reported. Without a pass the boot counter leads back to the previous generation.
#
# Whatever stages a generation (see ../deploy) writes its toplevel path to <stateDir>/pending.
#   1. a pending generation boots (reboot window timer, or whoever reboots the host).
#   2. health-gate must pass before boot-complete.target; systemd-bless-boot then makes the entry permanent.
#      Gate failure reboots; when the counter is exhausted systemd-boot falls back to the previous entry.
#   3. health-report tells Discord whether the pending system is the running one (success) or not (rolled back).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.health;
  bootMount = config.boot.loader.efi.efiSysMountPoint;
  sshPort = toString (lib.head config.services.openssh.ports);

  mkScript =
    name: file: runtimeInputs: extraEnv:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      text = ''
        export HEALTH_STATE=${cfg.stateDir}
        export HEALTH_NOTIFY=${lib.getExe notify}
        ${extraEnv}
      ''
      + builtins.readFile file;
    };

  notify = pkgs.writeShellApplication {
    name = "health-notify";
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

  bootcount = mkScript "health-bootcount" ./bootcount.sh [
    pkgs.coreutils
    pkgs.gnused
  ] "export BOOT_DIR=${lib.escapeShellArg bootMount} BOOT_TRIES=${toString cfg.bootTries}";

  status = mkScript "health-status" ./status.sh [
    pkgs.coreutils
    pkgs.gnused
    pkgs.systemd
  ] "";

  gate = mkScript "health-gate" ./gate.sh [
    pkgs.coreutils
    pkgs.gawk
    pkgs.gnugrep
    pkgs.iproute2
    pkgs.systemd
    config.services.tailscale.package
  ] ''
    export GATE_TIMEOUT=${toString cfg.timeout}
    export REQUIRE_TAILSCALE=${if cfg.requireTailscale then "1" else "0"}
    export SSH_PORT=${sshPort}
    export BOOT_DIR=${lib.escapeShellArg bootMount}
  '';

  report = mkScript "health-report" ./report.sh [
    pkgs.coreutils
    pkgs.gnused
  ] "";

  window = mkScript "health-window" ./window.sh [
    pkgs.coreutils
    pkgs.systemd
  ] "";
in
{
  options.health = {
    enable = lib.mkEnableOption "the health agent (boot counting, health gate, reports)";

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/health";
      readOnly = true;
      description = "State of the agent: pending (staged toplevel), failed (rolled back toplevel), blessed (gate passed).";
    };

    webhookFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/health/discord-webhook";
      description = "File containing the Discord webhook URL. Missing file disables notifications.";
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
      description = "systemd calendar expression; at that time a pending staged generation is booted. Null: something else reboots.";
    };

    requireTailscale = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Fail the gate when the host has no tailnet address.";
    };

    timeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 180;
      description = "Seconds the gate waits for all checks to pass at the same time.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.boot.loader.systemd-boot.enable;
        message = "health requires systemd-boot (boot counting works on its loader entries).";
      }
    ];

    # nixpkgs has no boot counting for systemd-boot; arm the entry of the generation being installed.
    boot.loader.systemd-boot.extraInstallCommands = ''
      ${lib.getExe bootcount} "$1"
    '';
    # Upstream unit that renames the booted `+N` entry to a plain one once boot-complete.target is reached.
    systemd.targets.boot-complete.wants = [ "systemd-bless-boot.service" ];

    # A hung PID 1 must lead to a reset, otherwise the boot counter never advances.
    systemd.settings.Manager = {
      RuntimeWatchdogSec = lib.mkDefault "30s";
      RebootWatchdogSec = lib.mkDefault "10min";
    };

    systemd.services.health-gate = {
      description = "Health gate for the booted system generation";
      after = [ "multi-user.target" ];
      before = [ "boot-complete.target" ];
      requiredBy = [ "boot-complete.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe gate;
        TimeoutStartSec = cfg.timeout + 60;
      };
    };

    systemd.services.health-report = {
      description = "Report the outcome of a staged system generation";
      wantedBy = [ "multi-user.target" ];
      wants = [
        "network-online.target"
        "health-gate.service"
      ];
      after = [
        "network-online.target"
        "health-gate.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe report;
      };
    };

    systemd.services.health-window = lib.mkIf (cfg.rebootWindow != null) {
      description = "Reboot into a staged system generation";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe window;
      };
    };
    systemd.timers.health-window = lib.mkIf (cfg.rebootWindow != null) {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.rebootWindow;
        Persistent = true;
      };
    };

    # Group members can read the state and webhook (the deploy and rollout users).
    users.groups.health = { };
    systemd.tmpfiles.rules = [ "d ${cfg.stateDir} 0750 root health -" ];

    environment.systemPackages = [
      status
      notify
    ];
  };
}
