{ config, ... }:
let
  ram = 8 * 1024; # MiB, hardware-configuration.nix
in
{
  # NOTE; Plain ext4 on a single virtual disk; the host already provides caching and checksumming for the VHDX.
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
            "umask=0077" # Only root reads and writes the files
          ];
        };
      };

      # System state, home directories and projects.
      partitions.root = {
        name = "root";
        size = "16G";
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
      # NOTE; Sized to hold a full zswap pool uncompressed: zswap holds a swap slot for every page it stores, also for
      # pages that never reach the disk, so the swap space caps the uncompressed size of zswap. 2:1 is what the kernel
      # documentation expects of zram. Swap beyond that only wastes disk.
      # REF; https://docs.kernel.org/admin-guide/blockdev/zram.html (disksize)
      partitions.swap = {
        name = "swap";
        size = "${toString (ram * config.boot.zswap.maxPoolPercent / 100 * 2)}M"; # The full zswap pool at 2:1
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
