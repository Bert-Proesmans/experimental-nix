{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  # Generation 2 Hyper-V virtual machine (UEFI, SCSI disks, synthetic NIC).
  # Hyper-V VM settings: Secure Boot off, Dynamic Memory off for predictable build performance, Nested virtualization (ExposeVirtualizationExtensions) on.
  virtualisation.hypervGuest.enable = true;

  # Paravirtual storage (hv_storvsc) and network (hv_netvsc) come from the hypervGuest module.
  boot.initrd.availableKernelModules = [ "sd_mod" ];

  boot.kernelModules = [
    # Software watchdog; Hyper-V has no emulated hardware watchdog for systemd to arm.
    "softdog"
    # There is no harm in having both modules loaded at the same time.
    "kvm-amd"
    "kvm-intel"
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";

  # No physical hardware, so no firmware blobs are required.

  # Compressed cache in front of the swap partition (filesystems.nix); its shrinker moves cold pages on to the disk.
  # The module leaves out zswap.zpool on kernel 6.18+, which only has zsmalloc.
  boot.zswap.enable = true;

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;
}
