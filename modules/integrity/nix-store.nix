{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.proesmans.integrity;

  storeDevices = lib.filterAttrs (_: device: device.mountpoint == "/nix") cfg.devices;
  storeName = lib.head (lib.attrNames storeDevices);
  store = storeDevices.${storeName};

  integrityWatch = pkgs.writeNushellApplication {
    name = "nix-store-integrity-watch";
    runtimeInputs = [
      config.systemd.package # journalctl systemctl
    ];
    runtimeEnv = {
      VERIFY_UNIT = config.systemd.services.nix-store-verify.name;
      STORE_DEVICE = "/dev/mapper/${storeName}";
      STORE_BACKING_DEVICE = store.device;
    };
    text = builtins.readFile ./nix-store-integrity-watch.nu;
  };
in
{
  options.proesmans.integrity.nixStore.enable = lib.mkEnableOption ''
    the upkeep of the Nix store on its dm-integrity device. After an activation with a dirty bitmap (bitmap mode), the
    initrd repairs the store from the substituters before the switch to it, and waits until it can. On each checksum
    failure in the kernel log, the host verifies the store, at most once per 6 hours'';

  config = lib.mkIf cfg.nixStore.enable {
    assertions = [
      {
        assertion = storeDevices != { };
        message = "proesmans.integrity.nixStore.enable needs /nix on a dm-integrity device (a disko file system with integrityKey), and this host has none.";
      }
    ];

    ## Repair the store before the switch to it, after an activation with a dirty bitmap
    #
    # NOTE; The kernel would rebuild the checksums of dirty regions on access! Only the NAR hashes in the Nix database are trustworthy.
    # The initrd carries no nix, so nix-store of the host OS runs chrooted in /sysroot.
    # NOTE; This is a loop until the substituters (max-jobs=0) allow a full repair.
    boot.initrd.systemd.services = lib.mkIf (storeDevices != { } && store.uncleanMarker != null) {
      nix-store-repair = {
        description = "Repair the Nix store after an activation with a dirty dm-integrity bitmap";
        requiredBy = [ config.boot.initrd.systemd.targets.initrd.name ];
        before = [ config.boot.initrd.systemd.targets.initrd.name ];
        # NOTE; Literal: network-online.target comes from the upstream systemd units.
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        unitConfig = {
          ConditionPathExists = store.uncleanMarker;
          RequiresMountsFor = "/sysroot/nix";
        };
        environment = {
          NIX_CONF_DIR = "${config.system.build.etc}/etc/nix";
          NIX_SSL_CERT_FILE = config.security.pki.caBundle;
          NIX_REMOTE = "local";
          HOME = "/tmp";
        };
        # What nix needs inside /sysroot, in the private mount namespace of the unit: the API file systems, /tmp, and
        # an /etc that holds only the resolver of the initrd, so nothing lands in the /etc of the system.
        serviceConfig = {
          Type = "oneshot";
          BindPaths = [
            "/dev:/sysroot/dev"
            "/proc:/sysroot/proc"
          ];
          TemporaryFileSystem = [
            "/sysroot/etc"
            "/sysroot/tmp"
          ];
          BindReadOnlyPaths = [ "-/run/systemd/resolve/stub-resolv.conf:/sysroot/etc/resolv.conf" ];
        };
        # NOTE; No path: chroot and sleep are in /bin of the initrd (coreutils). A path would replace /bin in PATH.
        enableStrictShellChecks = true;
        script = ''
          until chroot /sysroot ${config.nix.package}/bin/nix-store --verify --check-contents --repair --max-jobs 0; do
            echo "nix-store-repair: the store is not repaired, retrying in 60s" >&2
            sleep 60
          done
        '';
      };
    };

    systemd.services.nix-store-verify = {
      description = "Verify the Nix store after a dm-integrity checksum failure";
      requires = [ config.systemd.sockets.nix-daemon.name ];
      after = [ config.systemd.sockets.nix-daemon.name ];
      # NOTE; The global /nix/store mount is read-only; the daemon works in its own namespace.
      environment.NIX_REMOTE = "daemon";
      # One run per 6 h, so a program re-reading a bad file cannot loop the verify.
      startLimitIntervalSec = 21600; # 6 hours
      startLimitBurst = 1;
      serviceConfig = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "idle";
      };
      path = [
        config.nix.package
      ];
      enableStrictShellChecks = true;
      script = ''
        nix-store --verify --check-contents
      '';
    };

    # Starts the verify on each checksum failure of the store device in the kernel log.
    systemd.services.nix-store-integrity-watch = {
      description = "Start nix-store-verify on dm-integrity checksum failures";
      wantedBy = [ config.systemd.targets.multi-user.name ];
      serviceConfig = {
        ExecStart = lib.getExe integrityWatch;
        Restart = "always";
      };
    };
  };
}
