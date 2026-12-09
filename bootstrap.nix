{
  inputs ? (import ./lon.nix),
  # x86_64-linux for the home hosts and the OCI E2 shapes; aarch64-linux for gale, built on an aarch64 builder:
  #   nix build -f bootstrap.nix --arg system '"aarch64-linux"' system.config.system.build.isoImage
  system ? "x86_64-linux",
}:
let
  lock = builtins.fromJSON (builtins.readFile ./lon.lock);
  lib = import ./lib.nix { inherit inputs; };
in
{
  outPath = ./.;

  # Build the system closure using; nix build -f bootstrap.nix system.config.system.build.toplevel
  # Build the bootable live ISO using; nix build -f bootstrap.nix system.config.system.build.isoImage
  # The ISO is written to result/iso/*.iso; boot it on the new machine and ssh to the "nixos" or "root" user.
  system = lib.nixosSystem {
    specialArgs = { inherit inputs lock; };
    modules = [
      ./modules

      { proesmans.host = "bootstrap"; }
      { nixpkgs.hostPlatform = system; }

      ./modules/personality/common.nix
      ./modules/personality/bootstrap
    ];
  };
}
