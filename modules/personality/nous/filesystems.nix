{ pkgs, ... }:
let
  rootDevice = "/dev/zram0";
in
{
  # NOTE; The root is ext4 on a zram device, every boot starts from the configuration alone.
  boot.initrd.kernelModules = [ "zram" ];

  # NOTE; The unit name dev-zram0.device and the sysfs paths /sys/block/zram0 below are derived by hand from rootDevice.
  boot.initrd.systemd.services.init-zram-root =
    assert rootDevice == "/dev/zram0";
    {
      description = "Initialize ZRAM Root Device";
      wantedBy = [ "initrd-root-device.target" ];
      requires = [ "dev-zram0.device" ];
      after = [ "dev-zram0.device" ];
      before = [
        "sysroot.mount"
        "shutdown.target"
      ];
      conflicts = [
        "initrd-switch-root.target"
        "shutdown.target"
      ];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = "15"; # Seconds
        UMask = "0077";
      };
      path = [
        pkgs.e2fsprogs # mkfs.ext4
      ];
      enableStrictShellChecks = true;
      # Disk size: 50% of the RAM, uncompressed.
      # The first line of /proc/meminfo is MemTotal, in KiB.
      script = ''
        echo zstd > /sys/block/zram0/comp_algorithm
        read -r _ total_kb _ < /proc/meminfo
        echo $(( total_kb * 512 )) > /sys/block/zram0/disksize
        # mke2fs has no long options.
        # -F: create the filesystem although zram0 is a whole device, not a partition
        # -L root: filesystem label
        # -O ^has_journal: no journal
        mkfs.ext4 -F -L root -O ^has_journal ${rootDevice}
      '';
    };

  fileSystems."/" = {
    device = rootDevice;
    fsType = "ext4";
    # Freed blocks go back to zram, and with them the RAM that held them.
    options = [ "discard" ];
    noCheck = true;
  };
  fileSystems."/persistent".neededForBoot = true;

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
