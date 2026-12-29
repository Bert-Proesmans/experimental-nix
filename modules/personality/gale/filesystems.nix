{ ... }:
{
  # Required by ZFS; must be unique per host (8 hex digits).
  # Generate using;
  # openssl rand -hex 4
  networking.hostId = "aa78c0a4";
  boot.supportedFilesystems = [ "zfs" ];
  # Disko labels every partition. The names in /dev/disk/by-id depend on the serial that OCI gives the volume.
  boot.zfs.devNodes = "/dev/disk/by-partlabel";

  boot.extraModprobeConfig = ''
    # Cap the ARC at 1 GiB (bytes).
    # NOTE; The 12 GB of RAM also holds the asset cache of nginx (3 GiB, tls-termination.nix), postgres and the machine
    # learning models of Immich.
    options zfs zfs_arc_max=1073741824
  '';

  services.zfs.autoScrub.enable = true; # Monthly

  # The boot volume also holds the encrypted layout of modules/encrypt (vault.nix).
  # WARN; The size is fixed at the install. /nix takes the rest of the disk (~66 GiB).
  #
  # Back of envelope calculation;
  #   - 15G database with its snapshots (database.nix)
  #   - 10G media cache (pictures-storage.nix)
  #   - 512M maintenance, below
  #   - What ZFS keeps for itself, ~7%
  # => 28G, so both can fill their quota without taking space from the other
  disko.devices.disk.main.content.partitions.zroot = {
    size = "28G";
    content = {
      type = "zfs";
      pool = "zroot";
    };
  };

  # Holds the state that grows: the database, and the cache of the media on buddy.
  # NOTE; ZFS encrypts the datasets itself, so `zfs send --raw` ships the database without showing the receiver any
  # plaintext.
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

    # Datasets below these are defined where they are used: database.nix, pictures-storage.nix.
    datasets = {
      # The encryption root: the datasets below it inherit its key, and ZFS mounts them at boot at the mountpoint in
      # their own `options`.
      # NOTE; The `mountpoint` of disko next to it stays unset, it would add a fileSystems entry.
      encryptionroot = {
        type = "zfs_fs";
        key = {
          name = "zfs-key";
          generate = "hex";
          length = 32; # bytes
        };
        options.mountpoint = "none";
      };

      # Reserved space.
      # HELP; Drop this reservation when the pool is full: deleting files takes space too (copy-on-write).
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
