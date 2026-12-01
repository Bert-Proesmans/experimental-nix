{ ... }:
{
  # Generation 2 Hyper-V virtual machine (UEFI, SCSI disks, synthetic NIC).
  # Hyper-V VM settings: Secure Boot off (or the "Microsoft UEFI Certificate Authority" template), Dynamic Memory off for predictable build performance.
  nixpkgs.hostPlatform = "x86_64-linux";

  # Enables the hv_* paravirtual drivers in the initrd, KVP/VSS/fcopy daemons and CPU/memory hotadd.
  virtualisation.hypervGuest.enable = true;

  boot.initrd.systemd.enable = true;
  # Paravirtual storage (hv_storvsc) and network (hv_netvsc) come from the hypervGuest module.
  # Nothing else is needed to find the root disk, so keep the initrd minimal.
  boot.initrd.availableKernelModules = [ "sd_mod" ];

  # Nested virtualization (requires ExposeVirtualizationExtensions on the host), needed for NixOS VM tests (boot/rollback tests).
  # There is no harm in having both modules loaded at the same time.
  boot.kernelModules = [
    # Software watchdog; Hyper-V has no emulated hardware watchdog for systemd to arm.
    "softdog"
    "kvm-amd"
    "kvm-intel"
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  # The Hyper-V UEFI firmware does not reliably persist boot entries; rely on the removable fallback path.
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";

  # No physical hardware, so no firmware blobs are required.

  # Compressed RAM swap; faster than disk-backed swap and does not need a swap partition.
  zramSwap.enable = true;

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;
}
