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
