{ config, ... }:
{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
  ];

  system.stateVersion = "26.05";

  # EXAMPLES; replace with the datasets of this host.
  proesmans.unlock.zfsDatasets = {
    logs.mountpoint = "/srv/logs";
    apps.mountpoint = "/srv/apps";
  };

  # The initrd recovery shell accepts the same keys as the user.
  boot.initrd.network.ssh.authorizedKeys =
    config.users.users.bert-proesmans.openssh.authorizedKeys.keys;

  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowTcpForwarding = "no";
      X11Forwarding = false;
      AllowAgentForwarding = "no";
      AllowStreamLocalForwarding = "no";
    };
  };
}
