{ ... }:
{
  imports = [
    ./backup.nix
    ./certificates.nix
    ./database.nix
    ./filesystems.nix
    ./hardware-configuration.nix
    ./pictures.nix
    ./pictures-storage.nix
    ./tls-termination.nix
    ./web-security.nix
  ];

  proesmans.integrity.nixStore.enable = true;
  proesmans.tailnet.enable = true;
}
