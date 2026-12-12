# OCI VM.Standard.A1.Flex.
# - CPU: 2 OCPU
# - RAM: 12 GB
# - Disk: 100 GB boot volume
{ ... }:
{
  imports = [ ../../oci/oci-hardware.nix ];

  nixpkgs.hostPlatform = "aarch64-linux";
}
