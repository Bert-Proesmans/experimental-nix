{
  # The root is a tmpfs: every boot starts from the configuration alone. What survives lives on /persistent
  # (default.nix lists it) and on the Nix store.
  # Plain ext4 on one virtual disk, the host already caches and checksums the VHDX. No ZFS: its ARC would compete with
  # the guest page cache for RAM.
  disko.devices.nodev."/" = {
    fsType = "tmpfs";
    mountOptions = [
      # Share of the memory budget (default.nix, limits).
      "size=35%"
      "mode=755"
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
            "umask=0077"
          ];
        };
      };

      partitions.persistent = {
        name = "persistent";
        size = "4G";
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
