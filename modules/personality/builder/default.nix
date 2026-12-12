{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
    ./build-next.nix
  ];

  system.stateVersion = "26.05";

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

  # nix-build evaluates ci.nix in this unit, outside the cgroup of the nix-daemon that runs the builds.
  # ASSUMPTION; the limits are not measured. Check with systemctl show build-next -p MemoryPeak.
  systemd.services.build-next.serviceConfig = {
    MemoryHigh = "40%";
    MemoryMax = "50%";
  };
}
