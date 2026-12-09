# Data at rest on an encrypted host (facts: encrypted = true): the keys volume and the data keys on it, the volumes
# they open, and dm-integrity. ./unlock opens the keys volume over the network.
{ ... }:
{
  imports = [
    ./disko.nix
    ./integrity.nix
    ./unlock
    ./vault.nix
    ./volume-keys.nix
    ./zfs.nix
  ];
}
