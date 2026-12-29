{ lib, ... }:
{
  # The initrd needs the NIC to reach its tang peers. nixpkgs already brings the drivers of the disks and the USB keyboard.
  # WARN; Assumes one of these common drivers. Check using;
  # lspci -k
  boot.initrd.availableKernelModules = [
    "e1000e"
    "igb"
    "r8169"
  ];

  # NOTE; udev only loads these when it finds a USB keyboard. Without them, one plugged in after the kernel module lock
  # (modules/personality/common.nix) stays dead until a reboot.
  # NOTE; kvm-intel or kvm-amd loads by itself: udev matches the vmx or svm flag of the CPU. Listing both here made the
  # one that does not match fail with a warning on every boot.
  boot.kernelModules = [
    "usbhid"
    "hid-generic"
  ];

  boot.loader.systemd-boot.enable = true;
  # NOTE; Every update of the kernel or initrd adds a copy to the ESP. Once the ESP is full, updates fail.
  boot.loader.systemd-boot.configurationLimit = 10; # Boot entries
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  hardware.enableRedistributableFirmware = true;

  disko.devices.disk.main.content.partitions.swap = {
    size = "4G";
    content = {
      type = "swap";
      # Discards the whole partition at swapon and every freed slot after, so the SSD knows those blocks are free.
      # NOTE; Swap has no integrity tags to forge, unlike the volumes of modules/encrypt/layout.nix. The SSD does see
      # which swap slots are in use.
      discardPolicy = "both";
      # A new random key at every boot.
      # NOTE; Without sectorSize cryptsetup takes the logical sector size of the disk, eg 512 bytes => 8 encryption
      # operations per swapped 4 KiB page instead of 1.
      randomEncryption = {
        enable = true;
        sectorSize = 4096; # bytes
      };
    };
  };
  # Compressed cache in front of the swap partition; its shrinker moves cold pages on to the disk.
  # REF; https://docs.kernel.org/admin-guide/mm/zswap.html
  boot.zswap.enable = true;

  boot.kernel.sysctl = {
    # Swap and file IO cost the same on the shared SSD.
    # HELP; zswap hits are cheaper still; raise towards 133 only if they dominate.
    "vm.swappiness" = 100;
    # No swap readahead: zswap decompresses per page, and the SSD has no seek penalty to amortise.
    "vm.page-cluster" = 0; # 2^0 = 1 page per swap fault
    # Absolute caps instead of 10%/20% of available memory, so a write-out to /nix cannot queue ahead of swap IO.
    # NOTE; These only apply to ext4 on /nix and /persistent, ZFS keeps its own limit (zfs_dirty_data_max).
    "vm.dirty_background_bytes" = 256 * 1024 * 1024; # 256 MiB
    "vm.dirty_bytes" = 2 * 1024 * 1024 * 1024; # 2 GiB
  };
}
