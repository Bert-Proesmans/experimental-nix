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

  # Create or replace a value with: maintainers/deploy.nu edit-secret builder <name>
  proesmans.secrets.discord-log-webhook = {
    file = ./secrets/discord-log-webhook.age;
    rotate = "Discord, server of the log channel: Server Settings > Integrations > Webhooks, delete the webhook of builder, New Webhook for the log channel, Copy Webhook URL";
    services = [ "notify-drain" ];
  };
  proesmans.secrets.discord-alert-webhook = {
    file = ./secrets/discord-alert-webhook.age;
    rotate = "Discord, server of the alert channel: Server Settings > Integrations > Webhooks, delete the webhook of builder, New Webhook for the alert channel, Copy Webhook URL";
    services = [ "notify-drain" ];
  };

  proesmans.services.notify = {
    enable = true;
    discord.log.webhookUrlCredential = "discord-log-webhook";
    discord.alert.webhookUrlCredential = "discord-alert-webhook";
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
