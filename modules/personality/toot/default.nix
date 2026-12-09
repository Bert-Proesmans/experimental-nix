{ ... }:
{
  imports = [
    ../../oci/oci-hardware-slim.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  proesmans.integrity.nixStore.enable = true;
}
