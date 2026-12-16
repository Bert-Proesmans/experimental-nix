{ lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "usbhid"
    "xhci_pci"
  ];
  # NOTE; (Nested) virtualization: kvm-intel or kvm-amd loads by itself, udev matches the vmx or svm flag of the CPU.
  # Listing both in boot.kernelModules made the one that does not match fail with a warning on every boot.

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  hardware.enableRedistributableFirmware = true;
}
