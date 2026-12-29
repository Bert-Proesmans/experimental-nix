# OCI VM.Standard.E2.1.Micro (Always Free), UEFI image.
# - CPU: 1/8 OCPU
# - RAM: 1 GB
# - Disk: 47 GB boot volume
{
  imports = [ ./oci-hardware.nix ];

  nixpkgs.hostPlatform = "x86_64-linux";

  # WARN; zram as large as RAM needs systemd-oomd to watch the slices (modules/oom.nix).
  zramSwap.memoryPercent = 100; # Of the RAM, uncompressed
  # Swap is small here: act at 70% instead of 90%.
  systemd.oomd.settings.OOM.SwapUsedLimit = "70%";
  # The kernel kills a process once the working set of the last second no longer fits, because there is no disk swap to
  # fall back on.
  boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 1000; # 1 second
  # NOTE; The kernel charges zram memory to no cgroup, so the swap of the builds needs a cap of its own.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "40%"; # Of the RAM
    MemoryMax = "55%"; # Of the RAM
    MemorySwapMax = "25%"; # Of the RAM, uncompressed in zram
  };
  services.journald.settings.Journal = {
    SystemMaxUse = "64M";
    RuntimeMaxUse = "32M";
  };
}
