{
  # Version-pinned dependencies, managed through the "lon" CLI.
  # Override a source with a local checkout using;
  # LON_OVERRIDE_<name>=/path/to/checkout nix build ...
  #
  # REF; https://github.com/nikstur/lon
  inputs ? (import ./lon.nix),
  # x86_64-linux for the home hosts and the OCI E2 shapes; aarch64-linux for gale.
  # Build the aarch64 ISO on an aarch64 builder using;
  # nix build -f bootstrap.nix --arg system '"aarch64-linux"' system.config.system.build.isoImage
  system ? "x86_64-linux",
}:
let
  lock = builtins.fromJSON (builtins.readFile ./lon.lock);
  lib = import ./lib.nix { inherit inputs; };
in
{
  # Setting outPath makes (toString self) work, eg "${self}/functionality.nix".
  outPath = ./.;

  # Build the system closure using;
  # nix build -f bootstrap.nix system.config.system.build.toplevel
  #
  # Build the bootable live ISO using;
  # nix build -f bootstrap.nix system.config.system.build.isoImage
  #
  # The ISO is written to result/iso/*.iso; boot it on the new machine and ssh to the "nixos" or "root" user.
  system = lib.nixosSystem {
    specialArgs = { inherit inputs lock; };
    modules = [
      ./modules

      {
        _file = __curPos.file;
        proesmans.facts.hostName = "bootstrap";
        nixpkgs.hostPlatform = system;
      }

      ./modules/personality/common.nix
      ./modules/personality/bootstrap
    ];
  };
}
