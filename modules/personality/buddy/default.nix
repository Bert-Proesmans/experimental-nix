{ ... }:
{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  proesmans.integrity.nixStore.enable = true;

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.05";
}
