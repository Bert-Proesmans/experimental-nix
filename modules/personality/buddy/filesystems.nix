{ config, lib, ... }:
let
  mainDisk = "/dev/disk/by-id/nvme-INTEL_SSDPEKKW256G7_BTPY64630GRV256D";
  slogDisk = "/dev/disk/by-id/ata-M4-CT128M4SSD2_00000000114708FF549B";

  storageDisk = device: {
    type = "disk";
    inherit device;

    content = {
      type = "gpt";

      partitions.zfs = {
        name = "zfs";
        # Whole disk allocated
        size = "100%";
        content = {
          type = "zfs";
          pool = "storage";
        };
      };
    };
  };
in
{
  # NOTE; The NVMe SSD holds the encrypted layout of modules/encrypt (vault.nix) like on the other hosts. ZFS on the
  # HDDs holds the data, encrypted natively so `zfs send --raw` ships it without the receiver ever seeing plaintext.

  # Required by ZFS; must be unique per host (8 hex digits). The hostId of buddy in the reference configuration.
  networking.hostId = "525346fb";
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;

  # NOTE; Most of the ARC and write tuning only matters for a pool of hard disks with a separate log device.
  boot.extraModprobeConfig = ''
    # Fix the transaction group commit timeout (seconds).
    # NOTE; The default has changed before.
    options zfs zfs_txg_timeout=5

    # Cap the ARC at 8 GiB (bytes), half of the 16 GiB RAM.
    # NOTE; ZFS 2.4 defaults to the larger of RAM - 1 GiB and 5/8 of RAM, 15 GiB here, and gives memory back slowly.
    options zfs zfs_arc_max=8589934592

    # Synchronous writes up to 1 MiB (bytes) go into the log whole, larger ones are written in place.
    # NOTE; Only applies when the log device is gone, the ZIL then lives on the data vdevs.
    options zfs zfs_immediate_write_sz=1048576

    # No prefetch: the HDDs have few IOPS and databases read randomly, a speculative read only adds latency.
    # HELP; Enable it again on a pool of SSDs.
    options zfs zfs_prefetch_disable=1
  '';

  services.zfs.autoScrub = {
    enable = true;
    interval = "weekly";
  };

  services.smartd = {
    enable = true;
    autodetect = true;
    defaults.monitored = lib.concatStringsSep " " [
      # NOTE; Short-form directives of smartd.conf(5), not smartctl options. Where a directive matches a smartctl option,
      # its line names that option; -a, -s, -W and -n only exist for smartd.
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

  proesmans.ephemeral.stateRoot = "/persistent";
  # SEEALSO; modules/ephemeral.nix, which explains these entries.
  preservation.preserveAt.${config.proesmans.ephemeral.stateRoot}.directories = [
    {
      directory = "/var/lib/systemd";
      inInitrd = true;
    }
    {
      directory = "/var/lib/nixos";
      inInitrd = true;
    }
    "/var/log"
  ];
  services.journald.settings.Journal = {
    SystemMaxUse = "250M";
    MaxRetentionSec = "4day";
  };

  disko.devices = {
    nodev."/" = {
      fsType = "tmpfs";
      mountOptions = [
        "size=256M"
        "mode=0755"
        "nodev"
      ];
    };

    disk.main = {
      type = "disk";
      device = mainDisk;
      # A blank SSD (no signature) is discarded whole before partitioning, so its controller knows every block is free.
      preCreateHook = ''
        if ! blkid ${mainDisk} >&2; then
          blkdiscard ${mainDisk}
        fi
      '';

      content = {
        type = "gpt";

        partitions.esp = {
          name = "ESP";
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        partitions.keys = {
          size = "128M";
          content = {
            type = "luks";
            name = "keys";
            # The recovery passphrase, the root key of the host. The data keys of the other volumes lie on this one.
            key = {
              name = "luks-recovery";
              generate = "passphrase";
              length = 44;
            };
            # NOTE; pbkdf2 is fine: the passphrases and keys are generated securely at random, not chosen by a person.
            # WARN; No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
            extraFormatArgs = [
              "--type"
              "luks2"
              "--cipher"
              "aes-xts-plain64"
              "--integrity" # Authenticated encryption, a tag per sector
              "hmac-sha256"
              "--sector-size"
              "4096" # bytes
              "--pbkdf"
              "pbkdf2"
            ];
            # Keep asking for the passphrase: the default of 3 tries drops into the emergency shell of the initrd.
            settings.crypttabExtraOpts = [ "tries=0" ];
            # No mountpoint: the initrd mounts it at keysDirectory itself.
            content = {
              type = "filesystem";
              format = "ext4";
            };
          };
        };
        partitions.persistent = {
          size = "4G";
          content = {
            type = "luks";
            name = "persistent";
            key = {
              name = "persistent-key";
              generate = "hex";
              length = 32;
            };
            # NOTE; pbkdf2 is fine: the passphrases and keys are generated securely at random, not chosen by a person.
            # WARN; No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
            extraFormatArgs = [
              "--type"
              "luks2"
              "--cipher"
              "aes-xts-plain64"
              "--integrity" # Authenticated encryption, a tag per sector
              "hmac-sha256"
              "--sector-size"
              "4096" # bytes
              "--pbkdf"
              "pbkdf2"
            ];
            # Direct mode: dm-integrity writes data and tag in place, without its journal, so a write lands on the disk
            # once instead of twice.
            # NOTE; --persistent stores the flag in the LUKS2 header at the first open (disko), every later activation
            # applies it by itself; crypttab has no option for it.
            #
            # WARN; A crash can leave a block whose data and tag disagree: reading it fails (EIO) until it is rewritten
            # whole, and a torn block of the ext4 journal can stop the mount of /persistent, so the boot. This requires a way
            # to remotely maintain the disk data from the initrd (e2fsck, rewriting blocks), which no host has.
            extraOpenArgs = [
              "--integrity-no-journal"
              "--persistent"
            ];
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = config.proesmans.ephemeral.stateRoot;
              mountOptions = [
                "noatime"
                "lazytime"
                "nodev"
                "nosuid"
              ];
            };
          };
        };
        # REF; https://search.nixos.org/options?query=swapDevices.*.randomEncryption
        partitions.swap = {
          size = "4G";
          content = {
            type = "swap";
            # Discards the whole partition at swapon and every freed slot after; the NVMe SSD then knows those blocks are
            # free.
            # NOTE; Fine here, unlike on the authenticated volumes: there are no integrity tags to forge. The SSD does see
            # which swap slots are in use.
            discardPolicy = "both";
            randomEncryption = {
              enable = true;
              allowDiscards = true; # Passes the discards of discardPolicy through dm-crypt
              # NOTE; Without it cryptsetup takes the logical sector size of the disk, eg 512 bytes => 8 encryption
              # operations per swapped 4 KiB page instead of 1.
              sectorSize = 4096; # bytes
            };
          };
        };
        # No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
        partitions.nix = {
          size = "100%";
          content = {
            type = "filesystem";
            device = "/dev/mapper/nix";
            format = "ext4";
            mountpoint = "/nix";
            mountOptions = [
              "noatime"
              "lazytime"
              "nodev"
              "nosuid"
              "commit=60" # seconds between journal commits
            ];
            integrityMode = "bitmap"; # One write; nix-store-repair recovers the store after an unclean shutdown
            integrityKey = {
              name = "nix-key";
              generate = "hex";
              length = 32;
            };
          };
        };
      };
    };

    # The separate intent log (SLOG) of pool storage.
    # NOTE; 4 GiB holds a few transaction groups of synchronous writes; the rest of the SSD stays unpartitioned as spare
    # area.
    # WARN; A lost SLOG falls back to the ZIL on the HDDs, a loss during a crash loses the last synchronous writes.
    disk.slog = {
      type = "disk";
      device = slogDisk;
      # A blank SSD (no signature) is discarded whole before partitioning, so its controller knows every block is free.
      preCreateHook = ''
        if ! blkid ${slogDisk} >&2; then
          blkdiscard ${slogDisk}
        fi
      '';

      content = {
        type = "gpt";

        partitions.zfs = {
          name = "zfs";
          size = "4G";
          content = {
            type = "zfs";
            pool = "storage";
          };
        };
      };
    };

    disk.storage-one = storageDisk "/dev/disk/by-id/ata-WDC_WD40EFPX-68C6CN0_WD-WX22D93FVL17";
    disk.storage-two = storageDisk "/dev/disk/by-id/ata-WDC_WD40EFRX-68N32N0_WD-WCC7K3VE4XDK";
    disk.storage-three = storageDisk "/dev/disk/by-id/ata-WDC_WD40EFRX-68N32N0_WD-WCC7K0EYF88K";

    zpool.storage = {
      type = "zpool";
      mode.topology = {
        type = "topology";
        vdev = [
          {
            mode = "raidz";
            members = [
              "storage-one"
              "storage-two"
              "storage-three"
            ];
          }
        ];
        log = [ { members = [ "slog" ]; } ];
      };
      options = {
        # 8 KiB sectors: a multiple of the 4 KiB sectors of the HDDs and of the 8 KiB pages of an NVMe vdev member later.
        ashift = "13";
        autotrim = "on";
      };
      rootFsOptions = {
        mountpoint = "none";
        # Fletcher is the fastest checksum.
        # HELP; Use blake3 when deduplication is on.
        checksum = "fletcher4";
        # Compresses better than lz4 at about the same throughput.
        compression = "zstd-fast-1";
        acltype = "posixacl";
        xattr = "sa";
        dnodesize = "auto";
        relatime = "on";
        recordsize = "128K";
        # File names compare after NFKC normalization: fullwidth "Ａ" (U+FF21) equals "A" (U+0041).
        normalization = "formKC";
        # Synchronous writes go to the SLOG whole, the HDDs only see the transaction group commit.
        logbias = "latency";
        # Nothing on the data runs or opens devices; a share to a guest cannot be used to elevate privileges.
        devices = "off";
        setuid = "off";
        exec = "off";
      };

      # A dataset that ZFS mounts sets options.mountpoint, the ZFS property, and leaves the disko mountpoint unset: that
      # one would add a fileSystems entry. Leaves go below a base dataset, defined where they are used:
      #   "encrypted/postgres/forgejo" = { type = "zfs_fs"; options.mountpoint = "/var/lib/postgresql"; };
      datasets = {
        # The encryption root; the datasets below it inherit its key. ZFS mounts the datasets at boot, not disko.
        encrypted = {
          type = "zfs_fs";
          key = {
            name = "zfs-key";
            generate = "hex";
            length = 32;
          };
          options.mountpoint = "none";
        };

        # The base datasets below hold the properties of a kind of data and are never mounted themselves.

        # Documents and other important files, the backups of computers.
        "encrypted/documents" = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            recordsize = "128K";
            # Text compresses well.
            compression = "zstd-5";
          };
        };

        # Pictures, video, music.
        "encrypted/media" = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            # The largest record that is a power of two below 10 MiB. One HDD seek (~10 ms) then reads a whole picture
            # instead of 64 records of 128K; reading 8M holds the disk ~50 ms. ZFS checksums and caches whole records.
            recordsize = "8M";
            # Media hardly compresses. ZFS gives up early on incompressible records, the sidecar files still gain.
            compression = "zstd-3";
          };
        };

        # Data files of a postgres server.
        "encrypted/postgres" = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            atime = "off";
            # Postgres pages are 8K. Below 1 MiB the HDD seek dominates a read, so any multiple of 8K up to 128K reads
            # alike; smaller records amplify writes less.
            recordsize = "32K";
            # Postgres caches the data itself (shared_buffers + page cache), the ARC keeps the metadata.
            primarycache = "metadata";
          };
        };

        # Databases of sqlite programs; set their page size to 64K.
        "encrypted/sqlite" = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            atime = "off";
            recordsize = "64K";
            primarycache = "metadata";
          };
        };

        # Disk images of virtual machines. qemu caches the image itself (cache=writeback).
        "encrypted/qemu" = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            atime = "off";
            acltype = "off";
            recordsize = "128K";
            primarycache = "none";
            compression = "zstd-5";
          };
        };

        # The landing zone of the backups of other hosts, one child per sender: backup/<host>.
        # NOTE; Outside `encrypted`: a raw stream keeps the encryption root and key of its sender, this host never holds
        # that key.
        #
        # Receive using;
        # zfs receive -u -x mountpoint
        # so the received datasets inherit mountpoint=none and never mount over a path of this host.
        #
        # WARN; The sender keeps the replication base: never snapshot or change the received datasets here.
        backup = {
          type = "zfs_fs";
          options = {
            canmount = "off";
            readonly = "on";
          };
        };

        # Reserved space.
        # HELP; A full pool cannot even delete files (copy-on-write) or change properties; drop the reservation to get out
        # of that.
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
