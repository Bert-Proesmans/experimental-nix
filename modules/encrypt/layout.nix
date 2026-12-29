# The disk layout of vault.nix: disk main, with the ESP and the encrypted volumes. The host file adds the device of disk
# main, other partitions like swap, and every other disk.
#
# NOTE; Disko makes the partitions in the order of their names, but nix last because it takes the rest of the disk.
{ config, lib, ... }:
let
  # Authenticated encryption of the LUKS volumes.
  # NOTE; pbkdf2 suffices: the passphrases and keys come from a secure random generator, a person never chooses them.
  # WARN; Leave allow-discards off: a discarded block gets a constant filler tag, which anyone can forge without the key.
  # REF; https://docs.kernel.org/admin-guide/device-mapper/dm-integrity.html (allow_discards)
  luksFormatArgs = [
    "--type"
    "luks2"
    "--cipher"
    "aes-xts-plain64"
    "--integrity" # A tag per sector
    "hmac-sha256"
    "--sector-size"
    "4096" # bytes
    "--pbkdf"
    "pbkdf2"
  ];
in
{
  proesmans.ephemeral.stateRoot = "/persistent";
  # The journal shares the 4G of the persistent volume.
  services.journald.settings.Journal = {
    SystemMaxUse = lib.mkDefault "250M";
    MaxRetentionSec = "4day";
  };
  proesmans.integrity.nixStore.enable = true;

  disko.devices.nodev."/" = {
    fsType = "tmpfs";
    mountOptions = [
      "size=256M" # Of RAM, at most
      "mode=0755"
      "nodev"
    ];
  };

  disko.devices.disk.main.type = "disk";
  disko.devices.disk.main.content.type = "gpt";
  disko.devices.disk.main.content.partitions = {
    esp = {
      name = "ESP";
      size = "1G";
      type = "EF00";
      content = {
        type = "filesystem";
        format = "vfat";
        mountpoint = "/boot";
        mountOptions = [
          "nosuid"
          "nodev"
          "noexec"
          "umask=0077" # Only root reads and writes the files
        ];
      };
    };

    keys = {
      size = "128M";
      content = {
        type = "luks";
        name = "keys";
        # The recovery passphrase, the root key of the host. The data keys of the other volumes lie on this one.
        key = {
          name = "luks-recovery";
          generate = "passphrase";
          length = 44; # characters
        };
        extraFormatArgs = luksFormatArgs;
        # Asks for the passphrase forever. The default of 3 tries drops into the emergency shell of the initrd.
        settings.crypttabExtraOpts = [ "tries=0" ];
        # The initrd mounts it by itself, at proesmans.encrypt.keysDirectory.
        content = {
          type = "filesystem";
          format = "ext4";
        };
      };
    };

    persistent = {
      size = "4G";
      content = {
        type = "luks";
        name = "persistent";
        key = {
          name = "persistent-key";
          generate = "hex";
          length = 32; # bytes
        };
        extraFormatArgs = luksFormatArgs;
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

    # WARN; Leave allow-discards off here too, for the same reason.
    nix = {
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
        # Writes data and tag once. After an unclean shutdown nix-store-repair recovers the store.
        integrityMode = "bitmap";
        integrityKey = {
          name = "nix-key";
          generate = "hex";
          length = 32; # bytes
        };
      };
    };
  };
}
