{ ... }:
{
  # NOTE; The boot volume holds the encrypted layout of modules/encrypt (vault.nix) like on the other hosts. This pool
  # next to it holds the state that grows: the database, and the cache of the media on buddy. The database is encrypted
  # natively, so `zfs send --raw` ships it without the receiver ever seeing plaintext.

  # Required by ZFS; must be unique per host (8 hex digits).
  # Generate using;
  # openssl rand -hex 4
  networking.hostId = "aa78c0a4";
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;
  # NOTE; Disko labels every partition. The names in /dev/disk/by-id depend on the serial OCI gives the volume.
  boot.zfs.devNodes = "/dev/disk/by-partlabel";

  boot.extraModprobeConfig = ''
    # Cap the ARC at 1 GiB (bytes).
    # NOTE; The 12 GB of RAM also holds the asset cache of nginx (3 GiB, tls-termination.nix), postgres and the machine
    # learning models of Immich.
    options zfs zfs_arc_max=1073741824
  '';

  services.zfs.autoScrub = {
    enable = true;
    interval = "monthly";
  };

  # NOTE; 12 GiB carries the quota of 10 GiB below, plus the reserved space and what ZFS keeps for itself (~4%).
  disko.devices.disk.main.content.partitions.zroot = {
    size = "12G";
    content = {
      type = "zfs";
      pool = "zroot";
    };
  };

  disko.devices.zpool.zroot = {
    type = "zpool";
    options = {
      ashift = "12"; # 2^12 = 4 KiB sectors
      autotrim = "on";
    };
    rootFsOptions = {
      mountpoint = "none";
      compression = "zstd-fast-1";
      acltype = "posixacl";
      xattr = "sa";
      dnodesize = "auto";
      atime = "off";
      # Nothing on the data runs or opens devices.
      devices = "off";
      setuid = "off";
      exec = "off";
    };

    # A dataset that ZFS mounts sets options.mountpoint, the ZFS property, and leaves the disko mountpoint unset. Leaves
    # are defined where they are used: database.nix, pictures-storage.nix.
    datasets = {
      # The encryption root; the datasets below it inherit its key. ZFS mounts the datasets at boot.
      #
      # WARN; Back this dataset up along with its children (backup.nix), at least once after every change of the key.
      # REF; https://sambowman.tech/blog/posts/mind-the-encryptionroot-how-to-save-your-data-when-zfs-loses-its-mind/
      encryptionroot = {
        type = "zfs_fs";
        key = {
          name = "zfs-key";
          generate = "hex";
          length = 32; # bytes
        };
        options = {
          mountpoint = "none";
          # The budget for everything that grows on this host: the database with its snapshots, and the media cache.
          quota = "10G";
        };
      };

      # Reserved space.
      # HELP; A full pool cannot even delete files (copy-on-write) or change properties; drop the reservation to get out
      # of that.
      maintenance = {
        type = "zfs_fs";
        options = {
          canmount = "off";
          refreservation = "512M";
        };
      };
    };
  };
}
