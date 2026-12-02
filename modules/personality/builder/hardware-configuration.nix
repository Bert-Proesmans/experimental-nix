{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  # Generation 2 Hyper-V virtual machine (UEFI, SCSI disks, synthetic NIC).
  # Hyper-V VM settings: Secure Boot off, Dynamic Memory off for predictable build performance, Nested virtualization (ExposeVirtualizationExtensions) on.
  virtualisation.hypervGuest.enable = true;

  boot.initrd.systemd.enable = true;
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

  # Compressed RAM swap; faster than disk-backed swap and does not need a swap partition.
  zramSwap.enable = true;

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;
}
