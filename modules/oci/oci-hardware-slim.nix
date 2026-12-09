# The Always Free VM.Standard.E2.1.Micro: 1 GB of RAM, 1/8 OCPU, zram only.
{ config, lib, ... }:
{
  imports = [ ./oci-hardware.nix ];

  # NOTE; zram as large as RAM is only safe because systemd-oomd watches the slices (modules/oom.nix).
  zramSwap.memoryPercent = 100; # Of RAM
  # Swap is small here: act at 70% instead of 90%.
  systemd.oomd.settings.OOM.SwapUsedLimit = "70%";
  # No disk to fall back on: when the working set of the last second does not fit, the kernel kills instead of thrashing.
  boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 1000; # 1 second
  # NOTE; zram memory is not charged to the cgroup, so cap the share of RAM and swap directly.
  systemd.services.nix-daemon = lib.mkIf config.nix.daemon.enable {
    serviceConfig = {
      MemoryHigh = "40%"; # Of physical memory
      MemoryMax = "55%"; # Of physical memory
      MemorySwapMax = "25%";
    };
  };
  services.journald.settings.Journal = {
    SystemMaxUse = "64M";
    RuntimeMaxUse = "32M";
  };
}
