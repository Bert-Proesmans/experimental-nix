# ARCHIVED
{
  boot.kernelParams = [
    "psi=1" # Send memory stats to userspace, used by systemd.oomd
  ];

  systemd.oomd = {
    enable = true;
    # NOTE; These high-level slices potentially hold the entire system.
    enableRootSlice = true;
    enableSystemSlice = true;
    enableUserSlices = true;
    settings.OOM = {
      DefaultMemoryPressureLimit = "60%"; # Systemd default
      DefaultMemoryPressureDurationSec = "20s"; # Fedora default
    };
  };

  # Keep cgroup accounting on so oomd and memory controls have full visibility.
  systemd.settings.Manager = {
    DefaultCPUAccounting = true;
    DefaultIOAccounting = true;
    DefaultMemoryAccounting = true;
    DefaultTasksAccounting = true;
  };

  # Protect the services required to log in and recover the machine.
  systemd.services.systemd-logind.serviceConfig.MemoryLow = "64M";
  systemd.services.sshd.serviceConfig.MemoryLow = "64M";
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "70%";
    MemoryMax = "90%";
  };
}
