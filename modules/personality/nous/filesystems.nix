{
  # The root is a tmpfs, every boot starts from the configuration alone.
  #
  # NOTE; A tmpfs page exists once, in RAM or compressed in zram, because a swap-in deletes the zram copy. ext4 on a zram
  # disk keeps every file in use twice: in the page cache and compressed in zram.
  # REF; https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/mm/shmem.c?h=v6.18 (shmem_swapin_folio)
  disko.devices.nodev."/" = {
    fsType = "tmpfs";
    mountOptions = [
      "size=50%" # Of the RAM, at most; the memory budget lives in hardware-configuration.nix
      "mode=0755"
      "nodev"
    ];
  };

  disko.devices.disk.main = {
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
          mountOptions = [
            "nosuid"
            "nodev"
            "noexec"
            "umask=0077" # Only root reads and writes the files
          ];
        };
      };

      partitions.persistent = {
        name = "persistent";
        size = "1G";
        content = {
          type = "filesystem";
          format = "ext4";
          mountpoint = "/persistent";
          mountOptions = [
            "noatime"
            "lazytime"
            "nodev"
            "nosuid"
          ];
        };
      };

      partitions.nix = {
        name = "nix";
        size = "100%";
        content = {
          type = "filesystem";
          format = "ext4";
          mountpoint = "/nix";
          mountOptions = [
            "noatime"
            "lazytime"
            "nodev"
            # Store paths never carry setuid bits (nix refuses to build them, wrappers live in /run/wrappers).
            "nosuid"
            # Longer journal commit interval; the store is reproducible and the nix database fsyncs on its own.
            "commit=60"
          ];
        };
      };
    };
  };
}
