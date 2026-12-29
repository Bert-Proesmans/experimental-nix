{ ... }:
{
  imports = [
    ./backup.nix
    ./certificates.nix
    ./database.nix
    ./dns.nix
    ./filesystems.nix
    ./hardware-configuration.nix
    ./pictures.nix
    ./pictures-storage.nix
    ./remote-builder.nix
    ./tls-termination.nix
    ./web-security.nix
  ];

  # WARN; The system of gale does not build before all of its secrets exist. Create them using;
  # maintainers/deploy.nu generate-secrets gale
  # maintainers/deploy.nu edit-secret gale tailscale-auth-key
  # maintainers/deploy.nu edit-secret gale cloudflare-zones-key
  # maintainers/deploy.nu edit-secret gale cloudflare-proesmans-key
  # maintainers/deploy.nu edit-secret gale immich-smtp
  # maintainers/deploy.nu edit-secret gale immich-oauth-secret

  proesmans.tailnet.enable = true;
}
