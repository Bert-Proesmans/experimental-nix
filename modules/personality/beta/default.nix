{
  imports = [
    ./backup.nix
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  # TODO; Enable when the webhooks exist, then store them using;
  # maintainers/deploy.nu edit-secret beta discord-alert-webhook
  # maintainers/deploy.nu edit-secret beta discord-log-webhook
  #
  # proesmans.services.notify.enable = true;

  # TODO; Enable when Tailscale has issued an auth key, then store it using;
  # maintainers/deploy.nu edit-secret beta tailscale-auth-key
  #
  # proesmans.tailnet.enable = true;

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.11";
}
