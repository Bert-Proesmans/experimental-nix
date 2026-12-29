# The disk layout of hosts with an SSD and three HDDs. The host file adds the device of every disk.
{ config, lib, ... }:
let
  mainDisk = config.disko.devices.disk.main.device;

  # The HDDs of pool storage.
  storageDisks = [
    "storage-one"
    "storage-two"
    "storage-three"
  ];
in
{
  imports = [ ./layout.nix ];

  boot.extraModprobeConfig = ''
    # Cap the ARC at 8 GiB (bytes), half of the 16 GiB RAM.
    # NOTE; ZFS 2.4 defaults to the larger of RAM - 1 GiB and 5/8 of RAM, 15 GiB here, and gives memory back slowly.
    options zfs zfs_arc_max=8589934592
  '';

  services.zfs.autoScrub = {
    enable = true;
    interval = "weekly";
  };

  services.smartd = {
    enable = true;
    defaults.monitored = lib.concatStringsSep " " [
      # The directives of smartd.conf(5); the trailing comments name the matching option of smartctl.
      # Automatic offline testing and attribute autosave, set once at startup.
      "-o on" # smartctl --offlineauto=on
      "-S on" # smartctl --saveauto=on
      # Health status, failing usage attributes, attribute changes, ATA error and self-test logs, pending sectors.
      "-a" # = -H -f -t -l error -l selftest -l selfteststs, and -C 197 -U 198 by default
      # Short self-test daily at 03:00, long self-test on the 1st of the month at 02:00.
      "-s (S/../.././03|L/../01/./02)"
      # Log temperature changes of 10 °C, inform at 40 °C, warn at 45 °C.
      "-W 10,40,45"
      # Skip disks in standby, so checking never spins them up.
      "-n standby,q" # q: no log message per skipped check
    ];
  };

  # The SSD holds the operating system. ZFS on the HDDs holds the data, encrypted natively, so `zfs send --raw` ships it
  # without the receiver ever seeing plaintext.
  disko.devices = {
    disk = {
      # Discards a blank SSD (no signature) whole before the partitioning, so its controller knows every block is free.
      main.preCreateHook = ''
        if ! blkid ${mainDisk} >&2; then
          blkdiscard ${mainDisk}
        fi
      '';
    }
    // lib.genAttrs storageDisks (_: {
      type = "disk";
      # An install keeps the contents, and imports the pool that is there.
      destroy = false;

      content = {
        type = "gpt";

        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "storage";
          };
        };
      };
    });

    # WARN; Disko adds no disk to a pool that exists, and leaves a dead one in it. An install also stops at a disk that is
    # in the host file but not in the machine, after it wiped disk main.
    #
    # WARN; Steps 2 and 3 only ran in a VM so far, without the partitions of disk main, and step 3 on the installer.
    #
    # Install a host after an HDD of the pool died using;
    #   1. Put the path of the new disk in the host file. Without a new disk, never ran yet, take the dead one out for this
    #      install only: its line in the host file, and its name in `storageDisks`, which every host shares.
    #   2. Run the install.
    #   3. Put the new HDD in the place of the dead one, by the GUID of the dead one.
    #      host: sudo zpool status -g storage
    #      host: sudo zpool replace storage <guid> /dev/disk/by-partlabel/disk-<name>-zfs
    #   4. Check after every install that each disk is there and ONLINE.
    #      host: sudo zpool status storage
    zpool.storage = {
      type = "zpool";
      # WARN; Disko overwrites the HDDs with a new pool when the import fails. Stop there while they still hold data.
      #
      # NOTE; An imported pool starts without its key, and the mount step of disko looks for it at the path in the initrd.
      # The installer has it elsewhere, so load it here.
      preCreateHook = ''
        if ! zpool list storage && ! zpool import -N -f storage; then
          for disk in ${lib.concatStringsSep " " storageDisks}; do
            signatures=$(wipefs --noheadings "/dev/disk/by-partlabel/disk-$disk-zfs")
            if [ -n "$signatures" ]; then
              echo "Disk $disk holds data, but pool storage does not import. Import it by hand, or wipe the disks" >&2
              exit 1
            fi
          done
        elif [ "$(zfs get -H -o value keystatus storage/encrypted)" = unavailable ]; then
          zfs load-key -L file://${config.disko.devices.zpool.storage.datasets.encrypted.key.installerPath} storage/encrypted
        fi
      '';
      mode.topology = {
        type = "topology";
        vdev = [
          {
            mode = "raidz";
            members = storageDisks;
          }
        ];
      };
      options = {
        # 2^13 = 8 KiB sectors, for the 4 KiB sectors of the HDDs and the 8 KiB pages of an NVMe vdev member later.
        ashift = "13";
        autotrim = "on";
      };
      rootFsOptions = {
        mountpoint = "none";
        # Fletcher is the fastest checksum.
        # HELP; Use blake3 when deduplication is on.
        checksum = "fletcher4";
        # Compresses better than lz4, and still faster than the HDDs write.
        compression = "zstd-fast-1";
        acltype = "posixacl";
        xattr = "sa";
        dnodesize = "auto";
        relatime = "on";
        recordsize = "128K";
        # File names compare after NFKC normalization: fullwidth "Ａ" (U+FF21) equals "A" (U+0041).
        normalization = "formKC";
        # Programs and device nodes on the data stay inert, so a share to a guest cannot elevate privileges through them.
        devices = "off";
        setuid = "off";
        exec = "off";
      };

      # Datasets below these are defined where they are used, like in pictures.nix of buddy.
      datasets = {
        # The encryption root: the datasets below it inherit its key, and ZFS mounts them at boot at the mountpoint in
        # their own `options`.
        # NOTE; Leave the `mountpoint` option of disko next to `options` unset, it adds a fileSystems entry.
        encrypted = {
          type = "zfs_fs";
          key = {
            name = "zfs-key";
            generate = "hex";
            length = 32; # bytes
          };
          options.mountpoint = "none";
        };

        # The landing zone of the backups of other hosts, one child per sender: backup/<host>.
        # NOTE; Outside `encrypted`: a raw stream keeps the encryption root and key of its sender, and this host never
        # holds that key.
        # WARN; The sender keeps the replication base: never snapshot or change the received datasets here.
        # SEEALSO; modules/backup/pull.nix, syncoid receives here
        backup = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            readonly = "on";
          };
        };

        # Reserved space. A full pool cannot even delete files (copy-on-write) or change properties.
        # HELP; Drop the reservation to get out of that.
        maintenance = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            refreservation = "1G";
          };
        };
      };
    };
  };
}
