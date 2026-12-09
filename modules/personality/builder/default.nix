{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  proesmans.health.enable = true;

  proesmans.services.build-next.enable = true;

  proesmans.services.notify = {
    enable = true;
    # TEMPORARY; the webhook files are not provisioned yet, the sops secrets replace these paths.
    discord.log.webhookUrlFile = "/run/secrets/discord-log-webhook";
    discord.alert.webhookUrlFile = "/run/secrets/discord-alert-webhook";
  };

  # NOTE; A failed build says nothing about this host, and a reboot does not fix it.
  systemd.services.build-next.health.forget = true;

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
