# Data at rest on an encrypted host (facts: encrypted = true): the keys volume and the data keys on it, and the volumes
# they open. ./unlock opens the keys volume over the network.
{ ... }:
{
  imports = [
    ./disko.nix
    ./unlock
    ./vault.nix
    ./volume-keys.nix
  ];
}
