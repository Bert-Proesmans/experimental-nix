{ ... }:
{
  imports = [
    ./hardware-configuration.nix
  ];

  proesmans.integrity.nixStore.enable = true;
}
