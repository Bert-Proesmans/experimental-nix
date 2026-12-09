{ config, lib, ... }:
let
  cfg = config.proesmans.encrypt;

  zfsPools = lib.unique (map (root: lib.head (lib.splitString "/" root)) cfg.zfsEncryptionRoots);
in
{
  config = lib.mkIf (cfg.zfsEncryptionRoots != [ ]) {
    boot.initrd.supportedFilesystems.zfs = true;
    # NOTE; Stage 1 imports a pool only for a neededForBoot file system on it; these pools hold none. zfs-import-<pool>
    # of stage 2 skips a pool the initrd already imported.
    boot.zfs.extraPools = zfsPools;
    # NOTE; The keys are loaded in the initrd, the only place where the keys volume is open.
    boot.zfs.requestEncryptionCredentials = false;
    # Import the pools without mounting, and load the keys of the encryption roots from their data key files.
    # NOTE; Only the listed encryption roots (proesmans.encrypt.zfsEncryptionRoots) are unlocked. Any other encrypted
    # dataset, like a received backup, is skipped: its key is not on the keys volume, and asking for it would hang the
    # boot in the initrd.
    boot.initrd.systemd.services.zfs-load-keys = {
      description = "Import the ZFS pools and load their keys";
      wantedBy = [ config.boot.initrd.systemd.targets.initrd.name ];
      before = [ config.boot.initrd.systemd.targets.initrd.name ];
      # NOTE; Literal: systemd-modules-load.service comes from the upstream systemd units, config.boot.initrd.systemd.services
      # has no entry for it.
      after = [ "systemd-modules-load.service" ]; # Loads the zfs kernel module
      unitConfig = {
        DefaultDependencies = false;
        RequiresMountsFor = [ cfg.keysDirectory ];
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      # NOTE; No path: zpool and zfs are in /bin of the initrd (extraBin of the NixOS zfs module), seq and sleep in its
      # coreutils. A path would replace /bin in PATH.
      enableStrictShellChecks = true;
      # NOTE; zpool has no long flags: -d searches the devices in that directory, -N imports without mounting.
      script = ''
        pools=(${lib.escapeShellArgs zfsPools})
        roots=(${lib.escapeShellArgs cfg.zfsEncryptionRoots})
        for pool in "''${pools[@]}"; do
          # Loop while the disks are showing up
          for _ in $(seq 1 60); do
            zpool import -d ${lib.escapeShellArg config.boot.zfs.devNodes} -N "$pool" && break
            sleep 1
          done
        done
        for root in "''${roots[@]}"; do
          zfs load-key "$root"
        done
      '';
    };
    # NOTE; zfs-mount-generator makes a mount unit per dataset from /etc/zfs/zfs-list.cache/<pool>. ZED rewrites that
    # file on import and property changes, but only when it exists. Until then zfs-mount.service mounts the datasets.
    # REF; https://github.com/NixOS/nixpkgs/pull/517731
    #
    # WARN; The mountpoint property sits in unauthenticated pool metadata: whoever holds the disk decides where the
    # datasets mount.
    # TODO; Decide whether that is acceptable.
    systemd.tmpfiles.settings.zfs-list-cache = {
      "/etc/zfs/zfs-list.cache".d = { };
    }
    // lib.genAttrs (map (pool: "/etc/zfs/zfs-list.cache/${pool}") zfsPools) (_: {
      f = { };
    });
  };
}
