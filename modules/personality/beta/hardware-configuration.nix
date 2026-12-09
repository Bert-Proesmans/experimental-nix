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
}
