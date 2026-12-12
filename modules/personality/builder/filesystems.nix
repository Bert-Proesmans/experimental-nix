{
  # Plain ext4 on a single virtual disk; the host already provides caching and checksumming for the VHDX.
  # ZFS is intentionally not used, its ARC would compete with the guest page cache for memory.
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
          # Only holds bootloader files; nothing there is ever executed by the running system.
          mountOptions = [
            "nosuid"
            "nodev"
            "noexec"
            "umask=0077"
          ];
        };
      };

      # System state, repository checkout and signing key.
      partitions.root = {
        name = "root";
        size = "8G";
        content = {
          type = "filesystem";
          format = "ext4";
          mountpoint = "/";
          mountOptions = [
            # No metadata write for every file read, flush timestamps lazily.
            "noatime"
            "lazytime"
            # Device nodes only exist on devtmpfs (/dev), never on disk.
            "nodev"
          ];
        };
      };

      # Backing store of zswap (hardware-configuration.nix). Not encrypted, like the rest of the disk.
      # Half of the RAM (hardware-configuration.nix); nothing hibernates, so swap need not hold all of it.
      # CONSTRAINT; zswap takes a swap slot for every page it stores, also for pages that never reach the disk. So 4G
      # caps what zswap and disk hold together at 4 GiB of uncompressed pages; at ~3:1 that is ~1.3 GiB of zswap pool.
      # The partition, not the pool cap (boot.zswap.maxPoolPercent, 25% = 4 GiB), is the limit; grow it to use more.
      partitions.swap = {
        name = "swap";
        size = "4G";
        content = {
          type = "swap";
          # Discard freed slots so the dynamic VHDX can shrink.
          discardPolicy = "both";
        };
      };

      # Nix store; grows with every build, so it gets the remaining space and can be wiped without losing state.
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
