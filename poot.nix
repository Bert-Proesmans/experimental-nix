{
  inputs ? (import ./lon.nix),
}:
let
  lock = builtins.fromJSON (builtins.readFile ./lon.lock);
  lib = import ./lib.nix { inherit inputs; };
in
{
  outPath = ./.;

  # Build the system closure using; nix build -f poot.nix system.config.system.build.toplevel
  system = lib.nixosSystem {
    specialArgs = { inherit inputs lock; };
    modules = [

      # Build the disk partitioning script using; nix build -f poot.nix system.config.system.build.diskoScript
      (inputs.disko + "/module.nix")

      ./modules

      { proesmans.host = "poot"; }

      ./modules/personality/common.nix
      ./modules/personality/poot
    ];
  };
}
