# Hyper-V generation 2 VM, Secure Boot off.
# - CPU: 8 vCPU, nested virtualization on
# - RAM: 8 GiB, Dynamic Memory off
# - Disk: 40 GB
{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  virtualisation.hypervGuest.enable = true;

  boot.initrd.availableKernelModules = [ "sd_mod" ];

  boot.kernelModules = [
    # Software watchdog; Hyper-V has no emulated hardware watchdog for systemd to arm.
    "softdog"
    # Load both; the one that does not match the CPU does no harm.
    "kvm-amd"
    "kvm-intel"
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";

  # nous must not write (much) to persistent storage, so no disk swap: anonymous memory, like the tmpfs root, stays
  # in RAM. zram is then the only swap device, so it cannot clog with cold pages ahead of a disk swap (LRU inversion).
  zramSwap.enable = true;
  # The kernel leaves zswap off (CONFIG_ZSWAP_DEFAULT_ON unset); in front of zram it would compress every page twice.
  boot.kernelParams = [ "zswap.enabled=0" ];
  # zram pages have no locality, so reading ahead 8 pages per swap fault only pollutes the swap cache.
  boot.kernel.sysctl."vm.page-cluster" = 0;

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;
}
