# A generation is healthy when health.target is green: it is blessed then, and checked every so often after. Everything
# that decides is systemd; boot counting (boot.loader.systemd-boot.bootCounting) is the rest.
#
# BOOT
#   health.target                     green when multi-user.target is reached and every check passed
#           ^ Requires=, After=       health-<name>.service (health.checks), systemd-boot-check-no-failures.service
#   boot-complete.target              only started when the boot entry has a boot counter (a generation on trial), by
#           ^ Requires=               systemd-bless-boot.service, which blesses the entry when it is reached: green.
#           |                         Red, or no green within the grace period (JobTimeoutSec=): OnFailure= starts
#           |                         health-reboot.service, which reboots when another boot entry has tries left. Else
#           |                         the boot stays up, and the unit is the failure in the journal.
#   health-cleanup.service            once green, and after the blessing (Requires=, After=): the generations
#
# RUNTIME
#   health-runtime.timer              Requires=, After= health.target, so only green boots are checked, every interval
#           | starts
#   health-runtime.service            starts the checks again; when one fails, so does this, and OnFailure= is the alert
#
# A boot entry on a blessed generation has no boot counter, so boot-complete.target is not started: a blessed generation
# that is unhealthy never reboots. The units that multi-user.target wants have DefaultDependencies=no: they come after
# multi-user.target, and a unit that is wanted by it is ordered before it, if it has default dependencies.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.health;
  sshd = config.services.openssh;
  bootMount = config.boot.loader.efi.efiSysMountPoint;
  efivars = "/sys/firmware/efi/efivars";

  fallback = pkgs.writeNushellApplication {
    name = "health-fallback";
    runtimeEnv = {
      HEALTH_BOOT_ENTRIES = "${bootMount}/loader/entries";
      HEALTH_BOOT_COUNT_PATH = "${efivars}/LoaderBootCountPath-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f";
    };
    text = builtins.readFile ./fallback.nu;
  };

  cleanup = pkgs.writeNushellApplication {
    name = "health-cleanup";
    runtimeInputs = [
      config.nix.package
      pkgs.coreutils
    ];
    runtimeEnv.HEALTH_INSTALL_BOOT_LOADER = config.system.build.installBootLoader;
    text = builtins.readFile ./cleanup.nu;
  };

  # What every unit of the module has in common: no privileges, and no view of the system. The units run in a chroot that
  # holds the closure of their program (`confinement`), plus the paths that each unit opts in to.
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
    RestrictAddressFamilies = "AF_UNIX";
  };
  confinement = {
    enable = true;
    binSh = null;
  };

  # A unit that asks systemd about units: systemctl and the D-Bus socket are paths, so they can be opted in to. systemctl
  # does not look for the manager in a chroot, unless told otherwise.
  talksToSystemd = {
    environment.SYSTEMD_IGNORE_CHROOT = "1";
    serviceConfig.BindReadOnlyPaths = [
      "/run/systemd/private"
      "/run/systemd/system"
      "/run/dbus/system_bus_socket"
    ];
  };

  unitOf = name: "health-${name}.service";
  checkUnits = map unitOf (lib.attrNames cfg.checks);
  checks = [ "systemd-boot-check-no-failures.service" ] ++ checkUnits;

  # Any port and address that sshd listens on will do for a probe: it is the connection that is made.
  sshTarget =
    if sshd.listenAddresses == [ ] then
      {
        addr = "127.0.0.1";
        port = null;
      }
    else
      lib.head sshd.listenAddresses;
in
{
  options.health = {
    enable = lib.mkEnableOption ''
      the health of a generation, at boot and after. A generation that does not turn healthy within the grace period is
      not blessed, and the machine reboots into the previous generation, when there is one. After a healthy boot the
      checks run every interval, and a failure is reported, never a reboot. Only boots are gated, not a live switch.

      The grace period is `systemd.targets.boot-complete.unitConfig.JobTimeoutSec`, the interval
      `systemd.timers.health-runtime.timerConfig.OnUnitInactiveSec`, the number of tries is
      `boot.loader.systemd-boot.bootCounting.tries`'';

    keepGenerations = lib.mkOption {
      type = lib.types.ints.positive;
      default = 2;
      description = ''
        Number of system generations to keep after a healthy boot, the running one included. Generations that are newer
        than the running one never turned healthy and are always deleted. The store is not garbage collected.
      '';
    };

    checks = lib.mkOption {
      default = { };
      description = ''
        Checks on top of the baseline (multi-user.target reached, no failed units, ssh answers). Each is the oneshot unit
        `health-<name>.service`, at boot and after it. For a check that is a service that must be up, and not started by
        the check, add it to `systemd.targets.health.requires` and `after` instead.
      '';
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            command = lib.mkOption {
              type = lib.types.nonEmptyListOf lib.types.str;
              example = lib.literalExpression ''[ (lib.getExe pkgs.curl) "--fail" "http://localhost:8080/health" ]'';
              description = "Healthy when this program, with these arguments and without a shell, exits with status 0.";
            };
            requisite = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Units that have to be active, and are not started for the check, that it runs after.";
            };
            readOnlyPaths = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "/etc/ssl" ];
              description = "Paths of the host that the command can read. It runs in a chroot with its closure and nothing else.";
            };
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {
    boot.loader.systemd-boot.bootCounting.enable = true;

    health.checks.ssh = lib.mkIf sshd.enable {
      requisite = [ (if sshd.startWhenNeeded then "sshd.socket" else "sshd.service") ];
      # Through the socket, the connection starts an instance, which is what a bad generation can break.
      command = [
        (lib.getExe' sshd.package "ssh-keyscan")
        "-T"
        "5"
        "-p"
        (toString (if sshTarget.port != null then sshTarget.port else lib.head sshd.ports))
        sshTarget.addr
      ];
    };

    systemd.targets = {
      health = {
        description = "Health of the boot";
        wantedBy = [ "multi-user.target" ];
        requires = [ "multi-user.target" ] ++ checks;
        after = [ "multi-user.target" ] ++ checks;
        unitConfig.DefaultDependencies = false;
      };

      # Reached when health.target is green, which lets systemd-bless-boot bless the boot entry.
      boot-complete = {
        requires = [ "health.target" ];
        after = [ "health.target" ];
        onFailure = [ "health-reboot.service" ];
        unitConfig.JobTimeoutSec = lib.mkDefault "5min";
      };
    };

    systemd.services = lib.mapAttrs' (
      name: check:
      lib.nameValuePair "health-${name}" {
        description = "Health check ${name}";
        requisite = check.requisite;
        after = check.requisite;
        inherit confinement;
        serviceConfig = hardening // {
          Type = "oneshot";
          ExecStart = utils.escapeSystemdExecArgs check.command;
          TimeoutStartSec = "1min";
          # What a check says on failure is on stderr; on success it is noise (the host keys, for ssh).
          StandardOutput = "null";
          BindReadOnlyPaths = check.readOnlyPaths;
          PrivateNetwork = false;
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_NETLINK"
            "AF_INET"
            "AF_INET6"
          ];
        };
      }
    ) cfg.checks
    // {
      # What systemd ships to gate boot-complete.target on no failed units. Here it is a check, not part of upstreamUnits.
      # After the checks: a check that failed is a failed unit.
      systemd-boot-check-no-failures = {
        description = "Check if any system units failed";
        after = [ "multi-user.target" ] ++ checkUnits;
        inherit confinement;
        serviceConfig = hardening // {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/lib/systemd/systemd-boot-check-no-failures";
          BindReadOnlyPaths = [ "/run/dbus/system_bus_socket" ];
        };
      };

      # For a unit that may fail without it being a problem of the host: `onFailure = [ "health-forget@%N.service" ]`.
      # It is not a failed unit then, which is what the check above counts. Not for a unit that is reported on failure: the
      # report reads the result.
      "health-forget@" = lib.mkMerge [
        talksToSystemd
        {
          description = "Forget that %i failed";
          inherit confinement;
          serviceConfig = hardening // {
            Type = "oneshot";
            ExecStart = "${lib.getExe' config.systemd.package "systemctl"} reset-failed %i";
          };
        }
      ];

      health-reboot = {
        description = "Reboot into the previous generation";
        unitConfig.SuccessAction = "reboot";
        inherit confinement;
        serviceConfig = hardening // {
          Type = "oneshot";
          # Fails, and stays up, when there is nothing to reboot to.
          ExecStart = lib.getExe fallback;
          BindReadOnlyPaths = [
            "${bootMount}/loader/entries"
            efivars
          ];
        };
      };

      health-runtime = lib.mkMerge [
        talksToSystemd
        {
          description = "Check the health after boot";
          onFailure = lib.optional config.services.notify.enable "notify-alert@%N.service";
          inherit confinement;
          serviceConfig = hardening // {
            Type = "oneshot";
            ExecStart = utils.escapeSystemdExecArgs (
              [
                (lib.getExe' config.systemd.package "systemctl")
                "start"
              ]
              ++ checks
            );
          };
        }
      ];

      # Once green, after the blessing. A switch does not run it again.
      health-cleanup = {
        description = "Forget failed and old generations after a healthy boot";
        unitConfig.DefaultDependencies = false;
        wantedBy = [ "multi-user.target" ];
        requires = [ "health.target" ];
        after = [
          "health.target"
          "systemd-bless-boot.service"
        ];
        restartIfChanged = false;
        environment = {
          HOME = "/tmp";
          NIX_REMOTE = "daemon";
        };
        inherit confinement;
        serviceConfig = hardening // {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = utils.escapeSystemdExecArgs [
            (lib.getExe cleanup)
            (toString cfg.keepGenerations)
          ];
          # Writes the profile and the boot entries. The store holds the generations and the boot loader installer.
          BindPaths = [
            "/nix/var/nix/profiles"
            bootMount
            "-${efivars}"
          ];
          ReadWritePaths = [
            "/nix/var/nix/profiles"
            bootMount
            "-${efivars}"
          ];
          BindReadOnlyPaths = [
            "/nix/store"
            "/nix/var/nix/daemon-socket"
            "/run/booted-system"
            "/run/current-system"
            "/etc/machine-id"
          ];
          PrivateUsers = false;
          SystemCallFilter = [ "@system-service" ];
          MemoryDenyWriteExecute = false;
        };
      };
    };

    systemd.timers.health-runtime = {
      description = "Check the health after boot";
      wantedBy = [ "multi-user.target" ];
      requires = [ "health.target" ];
      after = [ "health.target" ];
      unitConfig.DefaultDependencies = false;
      timerConfig = {
        OnActiveSec = lib.mkDefault "5min";
        OnUnitInactiveSec = lib.mkDefault "5min";
      };
    };

    # A hung systemd, or a hung shutdown, resets the machine instead of waiting for someone to notice. Without a watchdog
    # device systemd only logs it. A kernel panic reboots too, instead of halting.
    systemd.settings.Manager = {
      RuntimeWatchdogSec = lib.mkDefault "30s";
      RebootWatchdogSec = lib.mkDefault "10min";
    };
    boot.kernelParams = [ "panic=10" ];
  };
}
