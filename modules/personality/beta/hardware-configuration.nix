# Bare metal.
# - CPU: Intel 6000 series
# - RAM: 16 GiB
# - Disk: 256 GB SSD, 3x 4 TB HDD for ZFS (one in filesystems.nix so far)
{ lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "usbhid"
    "xhci_pci"
    # WARN; Assumes the NIC is one of these common drivers. The initrd needs it to reach its tang peers. Check using;
    # lspci -k
    "e1000e"
    "igb"
    "r8169"
  ];
  # NOTE; (Nested) virtualization: kvm-intel or kvm-amd loads by itself, udev matches the vmx or svm flag of the CPU.
  # Listing both in boot.kernelModules made the one that does not match fail with a warning on every boot.

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  hardware.enableRedistributableFirmware = true;

  # Compressed cache in front of the swap partition (filesystems.nix); its shrinker moves cold pages on to the disk.
  # REF; https://docs.kernel.org/admin-guide/mm/zswap.html
  boot.zswap.enable = true;

  boot.kernel.sysctl = {
    # Swap and file IO cost the same on the shared SSD.
    # HELP; zswap hits are cheaper still; raise towards 133 only if they dominate.
    "vm.swappiness" = 100;
    # No swap readahead: zswap decompresses per page, and the SSD has no seek penalty to amortise.
    "vm.page-cluster" = 0; # 2^0 = 1 page per swap fault
    # Absolute caps instead of 10%/20% of available memory, so a write-out to /nix cannot queue ahead of swap IO.
    # NOTE; ZFS keeps its own dirty data limit (zfs_dirty_data_max); these only apply to ext4 on /nix and /persistent.
    "vm.dirty_background_bytes" = 256 * 1024 * 1024; # 256 MiB
    "vm.dirty_bytes" = 2 * 1024 * 1024 * 1024; # 2 GiB
  };
}
