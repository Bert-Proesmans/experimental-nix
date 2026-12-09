{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
    ./build-next.nix
  ];

  system.stateVersion = "26.05";
  networking.hostName = "builder";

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
}
