{ ... }:
{
  imports = [
    ./backup.nix
    ./filesystems.nix
    ./hardware-configuration.nix
    ./pictures.nix
  ];

  proesmans.integrity.nixStore.enable = true;
  proesmans.tailnet.enable = true;

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.11";
}
