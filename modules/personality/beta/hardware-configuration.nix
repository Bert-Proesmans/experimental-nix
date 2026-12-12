# Bare metal.
# - CPU: Intel 6000 series
# - RAM: 16 GiB
# - Disk: 256 GB SSD, 3x 4 TB HDD for ZFS (not in filesystems.nix yet)
{ lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "usbhid"
    "xhci_pci"
    # ASSUMPTION; the NIC is one of these common drivers (check `lspci -k`). The initrd needs it to reach its tang peers.
    "e1000e"
    "igb"
    "r8169"
  ];
  # Enables (nested) virtualization through hardware acceleration.
  # There is no harm in having both modules loaded at the same time.
  boot.kernelModules = [
    "kvm-amd"
    "kvm-intel"
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  hardware.enableRedistributableFirmware = true;

  # No swap before, so the swap rule of systemd-oomd had nothing to watch. zram: nothing reaches the encrypted disks,
  # nothing to unlock, and no swap on ZFS.
  zramSwap.enable = true;
  # The kernel leaves zswap off (CONFIG_ZSWAP_DEFAULT_ON unset); in front of zram it would compress every page twice.
  boot.kernelParams = [ "zswap.enabled=0" ];
  # zram pages have no locality, so reading ahead 8 pages per swap fault only pollutes the swap cache.
  boot.kernel.sysctl."vm.page-cluster" = 0;
}
