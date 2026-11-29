{ lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.systemd.enable = true;
  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "usbhid"
    "xhci_pci"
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
}
