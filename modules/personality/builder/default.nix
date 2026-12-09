{ config, ... }:
{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  proesmans.health.enable = true;

  proesmans.services.build-next.enable = true;

  ## Signing
  #
  # NOTE; The nix daemon signs every path it builds, so the other hosts accept those paths from the binary cache and
  # from maintainers/update.nu push (modules/binary-cache). deploy.nu generates the key pair and records its public key
  # in discovered.json (proesmans.secrets.nix-signing-key.publicKey), which modules/binary-cache trusts.
  #
  # Make the key pair using;
  # maintainers/deploy.nu generate-secrets builder
  #
  # WARN; A path that was in the store before the key, or that root built, has no signature by it, and another host
  # refuses a system that needs one. Sign them after an install, after replacing the key, and after a build by root,
  # using;
  # nix store info --store daemon && sudo nix store sign --all --key-file /run/credentials/nix-daemon.service/nix-signing-key
  #
  # NOTE; The first command starts nix-daemon, because its credential exists only while it runs and a boot leaves it off
  # until something connects.
  #
  # Rotate it: copy the current public key into publicKeys of modules/binary-cache, delete secrets/nix-signing-key.age,
  # then make a new key pair using;
  # maintainers/deploy.nu generate-secrets builder
  #
  # Update every other host first and builder last, because builder signs with the new key as soon as it runs a system
  # that carries it. Sign the store with it, see above, and only then remove the copied public key.
  proesmans.secrets.nix-signing-key = {
    generate = "nix-signing-key";
  };
  systemd.services.nix-daemon.secrets = [ config.proesmans.secrets.nix-signing-key.name ];
  # NOTE; Only the daemon gets the key, through its environment. The credential exists only while nix-daemon runs: with
  # the path in nix.conf, a build by root (which skips the daemon) would be signed or fail depending on that. Now it is
  # never signed.
  # NOTE; %d is the credential directory of the unit, systemd expands it in Environment=.
  systemd.services.nix-daemon.environment.NIX_CONFIG =
    "secret-key-files = %d/${config.proesmans.secrets.nix-signing-key.name}";

  # Create or replace a value using;
  # maintainers/deploy.nu edit-secret builder <name>
  proesmans.secrets.discord-log-webhook = {
    rotate = "Discord, server of the log channel: Server Settings > Integrations > Webhooks, delete the webhook of builder, New Webhook for the log channel, Copy Webhook URL";
  };
  proesmans.secrets.discord-alert-webhook = {
    rotate = "Discord, server of the alert channel: Server Settings > Integrations > Webhooks, delete the webhook of builder, New Webhook for the alert channel, Copy Webhook URL";
  };

  proesmans.services.notify = {
    enable = true;
    discord.log.webhookUrlCredential = config.proesmans.secrets.discord-log-webhook.name;
    discord.alert.webhookUrlCredential = config.proesmans.secrets.discord-alert-webhook.name;
  };

  # NOTE; A failed build says nothing about this host, and a reboot does not fix it.
  systemd.services.build-next.health.forget = true;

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
  system.stateVersion = "26.11";
}
