{ config, ... }:
{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  proesmans.health.enable = true;

  proesmans.services.build-next.enable = true;

  # Create or replace a value using;
  # maintainers/deploy.nu edit-secret builder <name>
  proesmans.secrets.discord-log-webhook = {
    rotate = "Discord, server of the log channel: Server Settings > Integrations > Webhooks, delete the webhook of builder, New Webhook for the log channel, Copy Webhook URL";
    services = [ "notify-drain" ];
  };
  proesmans.secrets.discord-alert-webhook = {
    rotate = "Discord, server of the alert channel: Server Settings > Integrations > Webhooks, delete the webhook of builder, New Webhook for the alert channel, Copy Webhook URL";
    services = [ "notify-drain" ];
  };

  proesmans.services.notify = {
    enable = true;
    discord.log.webhookUrlCredential = config.proesmans.secrets.discord-log-webhook.name;
    discord.alert.webhookUrlCredential = config.proesmans.secrets.discord-alert-webhook.name;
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
