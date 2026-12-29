{ ... }:
{
  imports = [
    ./database.nix
    ./filesystems.nix
    ./hardware-configuration.nix
    ./pictures.nix
    ./pictures-storage.nix
  ];

  # WARN; The system of gale does not build before all of its secrets exist. Create them using;
  # maintainers/deploy.nu generate-secrets gale
  # maintainers/deploy.nu edit-secret gale tailscale-auth-key
  # maintainers/deploy.nu edit-secret gale immich-smtp
  # maintainers/deploy.nu edit-secret gale immich-oauth-secret

  proesmans.tailnet.enable = true;
}
