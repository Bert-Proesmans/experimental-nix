{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  # Generation 2 Hyper-V virtual machine (UEFI, SCSI disks, synthetic NIC).
  # Hyper-V VM settings: Secure Boot off, Dynamic Memory off for predictable build performance, Nested virtualization (ExposeVirtualizationExtensions) on.
  virtualisation.hypervGuest.enable = true;

  # Paravirtual storage (hv_storvsc) and network (hv_netvsc) come from the hypervGuest module.
  boot.initrd.availableKernelModules = [ "sd_mod" ];

  # Software watchdog; Hyper-V has no emulated hardware watchdog for systemd to arm.
  # kvm-intel or kvm-amd loads by itself: udev matches the vmx or svm flag of the CPU. Listing both here made the one
  # that does not match fail with a warning on every boot.
  boot.kernelModules = [ "softdog" ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";

  # No physical hardware, so no firmware blobs are required.

  # Compressed cache in front of the swap partition (filesystems.nix); its shrinker moves cold pages on to the disk.
  # The module leaves out zswap.zpool on kernel 6.18+, which only has zsmalloc.
  boot.zswap.enable = true;

  # Root, /nix and swap share one VHDX.
  # ASSUMPTION; starting points, not measured. Check with vmstat 1, /proc/pressure/memory and /sys/kernel/debug/zswap/.
  boot.kernel.sysctl = {
    # Swap and file IO cost the same on the shared disk. zswap hits are cheaper still; raise towards 133 only if they
    # dominate.
    "vm.swappiness" = 100;
    # No swap readahead: zswap decompresses per page, and the disk has no seek penalty to amortise.
    "vm.page-cluster" = 0;
    # Absolute caps instead of 10%/20% of available memory, so a store write-out cannot queue ahead of swap IO.
    "vm.dirty_background_bytes" = 256 * 1024 * 1024;
    "vm.dirty_bytes" = 2 * 1024 * 1024 * 1024;
  };

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;
}
