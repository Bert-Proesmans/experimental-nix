{
  imports = [
    ../oci.nix
    ../oci-micro.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";
}
