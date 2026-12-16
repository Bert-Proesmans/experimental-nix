{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
    ./build-next.nix
  ];

  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowTcpForwarding = "no";
      AllowAgentForwarding = "no";
      AllowStreamLocalForwarding = "no";
      X11Forwarding = false;
    };
  };

  # NOTE; nix-build evaluates ci.nix in this unit, outside the cgroup of the nix-daemon that runs the builds.
  #
  # WARN; Assumes these limits fit; they are not measured. Check using;
  # systemctl show build-next --property=MemoryPeak
  systemd.services.build-next.serviceConfig = {
    MemoryHigh = "40%"; # of physical RAM
    MemoryMax = "50%"; # of physical RAM
  };

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.05";
}
