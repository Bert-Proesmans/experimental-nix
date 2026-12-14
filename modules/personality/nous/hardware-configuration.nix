# Hyper-V generation 2 VM, Secure Boot off.
# - CPU: 8 vCPU, nested virtualization on
# - RAM: 8 GiB, Dynamic Memory off
# - Disk: 40 GB
{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  virtualisation.hypervGuest.enable = true;

  boot.initrd.availableKernelModules = [ "sd_mod" ];

  # Software watchdog; Hyper-V has no emulated hardware watchdog for systemd to arm.
  # kvm-intel or kvm-amd loads by itself: udev matches the vmx or svm flag of the CPU. Listing both here made the one
  # that does not match fail with a warning on every boot.
  boot.kernelModules = [ "softdog" ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;

  # --- limits ---
  # 8 GiB of RAM (header), no swap: tmpfs content and anonymous memory stay in RAM.
  # Caps: / 50% uncompressed on zram (filesystems.nix), /tmp 10%, /dev/shm 5%, /run 5%, nix-daemon 45%.
  # Total: 82% of the RAM when zstd compresses the root 3:1 (best case, 17% of the RAM), 115% when it does not compress.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "40%";
    MemoryMax = "45%";
  };

  # IO accounting is the one systemd leaves off; memory and tasks accounting are on by default.
  systemd.settings.Manager.DefaultIOAccounting = true;

  services.journald.settings.Journal = {
    Storage = "volatile";
    RuntimeMaxUse = "256M";
    RuntimeMaxFileSize = "32M";
    MaxFileSec = "1day";
    MaxRetentionSec = "3day";
    RuntimeKeepFree = "128M";
  };

  systemd.coredump.settings.Coredump.Storage = "none";

  boot.tmp.useTmpfs = true;
  boot.tmp.tmpfsSize = "10%";
  boot.devShmSize = "5%";
  # Journal 256M + RuntimeKeepFree 128M fit in 5% (410M).
  boot.runSize = "5%";

  nix.settings = {
    max-jobs = 2;
    # Garbage collect when the store has less than 2 GiB free, until 10 GiB are free.
    min-free = 2 * 1024 * 1024 * 1024;
    max-free = 10 * 1024 * 1024 * 1024;
  };
}
