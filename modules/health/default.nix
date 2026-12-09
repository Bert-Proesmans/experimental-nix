{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.proesmans.health;
  toplevel = config;

  cleanup = pkgs.writeNushellApplication {
    name = "health-cleanup";
    runtimeInputs = [ config.nix.package ];
    runtimeEnv = {
      HEALTH_INSTALL_BOOT_LOADER = config.system.build.installBootLoader;
      # NOTE; The daemon deletes store paths: the store is a read-only mount here, the daemon is the one that may
      # remount it.
      NIX_REMOTE = "daemon";
    };
    text = builtins.readFile ./cleanup.nu;
  };

  runtime = pkgs.writeNushellApplication {
    name = "health-runtime";
    runtimeInputs = [ config.systemd.package ];
    text = builtins.readFile ./runtime.nu;
  };

  hardening = {
    CapabilityBoundingSet = ""; # none
    NoNewPrivileges = true;
    UMask = "0077";
    ProtectProc = "invisible";
    ProcSubset = "pid";
    ProtectKernelLogs = true;
    ProtectClock = true;
    ProtectHostname = true;
    LockPersonality = true;
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    SystemCallArchitectures = "native";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
      "~@resources"
    ];
    MemoryDenyWriteExecute = true;
    PrivateNetwork = true;
    RestrictAddressFamilies = "AF_UNIX"; # Only local sockets
  };
  unitOf = name: "health-${name}.service";
  checkUnits = map unitOf (lib.attrNames cfg.checks);
  checks = [ "systemd-boot-check-no-failures.service" ] ++ checkUnits;

  checkDefaults = lib.mapAttrs (_: lib.mkDefault) (
    hardening
    // {
      TimeoutStartSec = "1min"; # 1 minute
      StandardOutput = "null";
    }
  );
in
{
  imports = [ ./ssh.nix ];

  options.proesmans.health = {
    enable = lib.mkEnableOption ''
      the health gate. A boot that is not healthy within the grace period is not blessed, and the machine reboots into
      an entry with tries left. After a healthy boot the checks run every interval; a failure raises an alert, never a
      reboot. Only boots are gated, not a live switch.

      Grace period: `systemd.targets.boot-complete.unitConfig.JobTimeoutSec`, counted from the start of the boot
      transaction: it covers all of userspace, not only the checks. Interval:
      `systemd.timers.health-runtime.timerConfig.OnUnitInactiveSec`. Tries:
      `boot.loader.systemd-boot.bootCounting.tries`.'';

    keepFor = lib.mkOption {
      type = lib.types.strMatching "[0-9]+d";
      default = "7d";
      example = "30d";
      description = ''
        How long to keep old system generations after a healthy boot, in days: `<N>d`, the syntax of
        `nix-env --delete-generations`. The booted generation is made the current one and always kept, and so is the
        one that was current at the cutoff. A system younger than this keeps all its generations. The store is garbage
        collected afterwards.
      '';
    };

    checks = lib.mkOption {
      default = { };
      description = ''
        Checks on top of the baseline (multi-user.target reached, no failed units). Each is a oneshot unit
        `health-<name>.service` that runs at boot and every interval. For a service that must already be up, add it to
        `systemd.targets.health.requires` and `after` instead.
      '';
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            command = lib.mkOption {
              type = lib.types.nonEmptyListOf lib.types.str;
              example = lib.literalExpression ''[ (lib.getExe pkgs.curl) "--fail" "http://localhost:8080/health" ]'';
              description = "Healthy when this program, run with these arguments and no shell, exits 0.";
            };
            requisite = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Units that must already be active; the check runs after them and does not start them.";
            };
            serviceConfig = lib.mkOption {
              type = lib.types.attrsOf utils.systemdUtils.unitOptions.unitOption;
              default = { };
              example = lib.literalExpression ''
                {
                  PrivateNetwork = false;
                  RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
                  BindReadOnlyPaths = [ "/etc/resolv.conf" ];
                }
              '';
              description = ''
                Merged into the serviceConfig of the check unit. The check runs confined: a chroot with only the closure
                of `command`, no network, only AF_UNIX sockets, and the hardening of the module. Whitelist here what the
                check needs, e.g. `PrivateNetwork = false` with `RestrictAddressFamilies` to reach the network,
                `BindReadOnlyPaths` for files outside the nix store.
              '';
            };
          };
        }
      );
    };
  };

  options.systemd.services = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        {
          options.health.forget = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Whether a failure of this service is forgotten: it does not stay a failed unit, so it does not count
              against the health (systemd-boot-check-no-failures). For a service whose failure says nothing about the
              host, and that a reboot does not fix.
            '';
          };
          config.onFailure = lib.mkIf (config.health.forget && toplevel.proesmans.health.enable) [
            "health-forget@%N.service"
          ];
        }
      )
    );
  };

  config = lib.mkIf cfg.enable {
    # WARN; systemd-boot names a boot entry after a hash of its contents. When the contents change (kernel,
    # parameters, or a nixpkgs bump changing the entry format) the entry is a new one with a fresh try counter, and it
    # is gated again. A blessed entry has no counter, so it is never gated and never reboots.
    boot.loader.systemd-boot.bootCounting.enable = true;

    systemd.targets = {
      health = {
        description = "Health of the boot";
        wantedBy = [ config.systemd.targets.multi-user.name ];
        requires = [ config.systemd.targets.multi-user.name ] ++ checks;
        after = [ config.systemd.targets.multi-user.name ] ++ checks;
        unitConfig.DefaultDependencies = false;
      };

      boot-complete = {
        requires = [ "health.target" ];
        after = [ "health.target" ];
        onFailure = [ "reboot.target" ];
        unitConfig = {
          JobTimeoutSec = lib.mkDefault "5min"; # Grace period, counted from the start of the boot transaction
          OnFailureJobMode = "replace-irreversibly";
        };
      };
    };

    systemd.services =
      lib.mapAttrs' (
        name: check:
        lib.nameValuePair "health-${name}" {
          description = "Health check ${name}";
          requisite = check.requisite;
          after = check.requisite;
          confinement = {
            enable = true;
            binSh = null; # No /bin/sh in the chroot
          };
          serviceConfig = lib.mkMerge [
            checkDefaults
            check.serviceConfig
            {
              Type = "oneshot";
              ExecStart = utils.escapeSystemdExecArgs check.command;
            }
          ];
        }
      ) cfg.checks
      // {
        # NOTE; Ordered after the checks: a failed check then counts as a failed unit.
        systemd-boot-check-no-failures = {
          description = "Check if any system units failed";
          after = [ config.systemd.targets.multi-user.name ] ++ checkUnits;
          serviceConfig = hardening // {
            Type = "oneshot";
            ExecStart = "${config.systemd.package}/lib/systemd/systemd-boot-check-no-failures";
          };
        };

        "health-forget@" = {
          description = "Forget that %i failed";
          serviceConfig = hardening // {
            Type = "oneshot";
            ExecStart = "${lib.getExe' config.systemd.package "systemctl"} reset-failed %i";
          };
        };

        health-runtime = {
          description = "Check the health after boot";
          notify.failure = "alert";
          serviceConfig = hardening // {
            Type = "oneshot";
            ExecStart = utils.escapeSystemdExecArgs ([ (lib.getExe runtime) ] ++ checks);
          };
        };

        health-cleanup = {
          description = "Delete old generations and garbage collect after a healthy boot";
          # NOTE; No default dependencies: it runs after multi-user.target, which wants it (also health.target and the
          # timer).
          unitConfig.DefaultDependencies = false;
          wantedBy = [ config.systemd.targets.multi-user.name ];
          requires = [ "health.target" ];
          after = [
            "health.target"
            config.systemd.services.systemd-bless-boot.name
          ];
          restartIfChanged = false;
          serviceConfig = hardening // {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = utils.escapeSystemdExecArgs [
              (lib.getExe cleanup)
              cfg.keepFor
            ];
          };
        };
      };

    systemd.timers.health-runtime = {
      description = "Check the health after boot";
      wantedBy = [ config.systemd.targets.multi-user.name ];
      requires = [ "health.target" ];
      after = [ "health.target" ];
      unitConfig.DefaultDependencies = false;
      timerConfig = {
        OnActiveSec = lib.mkDefault "5min"; # First run, 5 minutes after the timer starts
        OnUnitInactiveSec = lib.mkDefault "5min"; # Interval
      };
    };

    systemd.settings.Manager = {
      RuntimeWatchdogSec = lib.mkDefault "30s"; # Hardware watchdog resets the machine when PID 1 hangs this long
      RebootWatchdogSec = lib.mkDefault "10min"; # Hardware watchdog resets the machine when a reboot hangs this long
    };
    boot.kernelParams = [
      "panic=10" # Reboot 10 seconds after a kernel panic
      # NOTE; Makes a failed initrd (no root disk, a failed initrd unit) crash the kernel, so `panic=10` reboots it.
      # Without this the emergency shell waits forever and boot counting never moves on to the next entry.
      #
      # Waiting for a disk to unlock (tang, passphrase on the console) is not a failure and does not reboot.
      "boot.panic_on_fail"
    ];
  };
}
