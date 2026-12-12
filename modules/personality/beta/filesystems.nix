{ config, lib, ... }:
let
  luks = import ../../unlock/luks.nix;
  pool = config.proesmans.unlock.zfsPool;
  zfsKey = {
    name = "zfs-key";
    role = "data";
    generate = "hex";
    length = 32;
    installerPath = "/tmp/zfs-key";
    rootPath = "/var/lib/zfs-keys/data.key";
  };
in
{
  proesmans.unlock.volumeKeys = [ zfsKey ];

  # Root and the Nix store are LUKS volumes like on the other hosts (modules/unlock). ZFS only holds the data that
  # `zfs send --raw` ships: it is encrypted natively, so the receiver never sees plaintext.

  # Required by ZFS; must be unique per host (8 hex digits).
  # Generate using: openssl rand -hex 4
  networking.hostId = "d918f084";
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;

  disko.devices = {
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

        # ASSUMPTION; the partition sizes. `data` takes the rest of the disk.
        partitions.root = {
          name = "root";
          size = "64G";
          content = luks "cryptroot" {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
            mountOptions = [
              "noatime"
              "lazytime"
              "nodev"
            ];
          };
        };

        partitions.nix = {
          name = "nix";
          size = "64G";
          content = luks "cryptnix" {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/nix";
            mountOptions = [
              "noatime"
              "lazytime"
              "nodev"
              "nosuid"
              "commit=60"
            ];
          };
        };

        partitions.zfs = {
          name = "zfs";
          size = "100%";
          content = {
            type = "zfs";
            inherit pool;
          };
        };
      };
    };

    zpool.${pool} = {
      type = "zpool";
      options = {
        ashift = "12";
        autotrim = "on";
      };
      rootFsOptions = {
        compression = "zstd";
        acltype = "posixacl";
        xattr = "sa";
        atime = "off";
        mountpoint = "none";
      };

      datasets = {
        # The encryption root; the datasets below it inherit its key, the data key zfs-key of proesmans.unlock.volumeKeys.
        # deploy.nu uploads the key for the format run (--disk-encryption-keys), then postCreateHook points the dataset at
        # the key on the installed root. hex means 64 hex digits. NixOS mounts the datasets (fileSystems in unlock/client.nix), not disko: the key file is not on the installer's root.
        encrypted = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            encryption = "aes-256-gcm";
            keyformat = "hex";
            keylocation = "file://${zfsKey.installerPath}";
          };
          postCreateHook = ''
            zfs set keylocation=file://${zfsKey.rootPath} "${pool}/$name"
          '';
        };
      }
      # One child per proesmans.unlock.zfsDatasets entry; it inherits the key of `encrypted`.
      // lib.mapAttrs' (
        name: _: lib.nameValuePair "encrypted/${name}" { type = "zfs_fs"; }
      ) config.proesmans.unlock.zfsDatasets;
    };
  };
}
