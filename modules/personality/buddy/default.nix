{ ... }:
{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.05";
}
