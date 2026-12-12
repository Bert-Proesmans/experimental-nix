# OCI VM.Standard.E2.1.Micro, UEFI image.
# - CPU: 1/8 OCPU
# - RAM: 1 GB
# - Disk: 47 GB boot volume
{
  imports = [
    ../oci.nix
    ../oci-micro.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";
}
