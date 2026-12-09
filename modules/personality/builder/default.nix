{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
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

  proesmans.health.enable = true;

  proesmans.services.build-next.enable = true;

  proesmans.services.notify = {
    enable = true;
    # TEMPORARY; the webhook files are not provisioned yet, the sops secrets replace these paths.
    discord.log.webhookUrlFile = "/run/secrets/discord-log-webhook";
    discord.alert.webhookUrlFile = "/run/secrets/discord-alert-webhook";
  };

  # A failed build says nothing about this host, and a reboot does not fix it.
  systemd.services.build-next.health.forget = true;

  # nix-build evaluates ci.nix in this unit, outside the cgroup of the nix-daemon that runs the builds.
  # ASSUMPTION; the limits are not measured. Check with systemctl show build-next -p MemoryPeak.
  systemd.services.build-next.serviceConfig = {
    MemoryHigh = "40%";
    MemoryMax = "50%";
  };
}
