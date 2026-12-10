{ pkgs, ... }:
{
  # The root is ext4 on a zram device, every boot starts from the configuration alone.
  boot.initrd.kernelModules = [ "zram" ];

  boot.initrd.systemd.services.init-zram-root = {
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
      TimeoutStartSec = "15";
      UMask = "0077";
    };
    # Disk size: 50% of the RAM, uncompressed.
    # The first line of /proc/meminfo is MemTotal, in KiB.
    script = ''
      echo zstd > /sys/block/zram0/comp_algorithm
      read -r _ total_kb _ < /proc/meminfo
      echo $(( total_kb * 512 )) > /sys/block/zram0/disksize
      ${pkgs.e2fsprogs}/bin/mkfs.ext4 -F -L root -O ^has_journal /dev/zram0
    '';
  };

  fileSystems."/" = {
    device = "/dev/zram0";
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
            "umask=0077"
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
