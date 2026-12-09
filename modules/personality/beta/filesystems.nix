{ config, ... }:
{
  # NOTE; The SSD holds the encrypted layout of modules/encrypt (vault.nix). ZFS on the HDD holds the data that
  # `zfs send --raw` ships: natively encrypted, so the receiver never sees plaintext.

  # Required by ZFS; must be unique per host (8 hex digits).
  # Generate using;
  # openssl rand -hex 4
  networking.hostId = "d918f084";
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;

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
      device = "/dev/sda";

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
        partitions.swap = {
          size = "4G";
          content = {
            type = "swap";
            # Discards the whole partition at swapon and every freed slot after, so the SSD knows those blocks are free.
            # NOTE; Fine here, unlike on the authenticated volumes: no integrity tags to forge. The SSD does see which swap
            # slots are in use.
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
        # WARN; No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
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

    # WARN; Assumes the first 4 TB HDD shows up as /dev/sdb. sdX follows the probe order of the controllers, a
    # /dev/disk/by-id/ path does not.
    disk.data = {
      type = "disk";
      device = "/dev/sdb";

      content = {
        type = "gpt";

        partitions.zfs = {
          name = "zfs";
          size = "100%";
          content = {
            type = "zfs";
            pool = "data";
          };
        };
      };
    };

    zpool.data = {
      type = "zpool";
      options = {
        ashift = "12"; # 2^12 = 4 KiB sectors
        autotrim = "on";
      };
      rootFsOptions = {
        compression = "zstd";
        acltype = "posixacl";
        xattr = "sa";
        atime = "off";
        mountpoint = "none";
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
            recordsize = "64K";
            primarycache = "metadata";
          };
        };

        # Disk images of virtual machines. qemu caches the image itself (cache=writeback).
        "encrypted/qemu" = {
          type = "zfs_fs";
          options = {
            canmount = "off";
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
