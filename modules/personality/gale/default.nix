{ ... }:
{
  imports = [ ../../oci/oci-hardware.nix ];

  nixpkgs.hostPlatform = "aarch64-linux";
}
