{
  # Version-pinned dependencies, managed through the "lon" CLI.
  # Override a source with a local checkout using;
  # LON_OVERRIDE_<name>=/path/to/checkout nix build ...
  #
  # REF; https://github.com/nikstur/lon
  inputs ? (import ./lon.nix),
}:
let
  lock = builtins.fromJSON (builtins.readFile ./lon.lock);
  lib = import ./lib.nix { inherit inputs; };
in
{
  # Setting outPath makes (toString self) work, eg "${self}/functionality.nix".
  outPath = ./.;

  # Build the system closure using;
  # nix build -f builder.nix system.config.system.build.toplevel
  system = lib.nixosSystem {
    specialArgs = { inherit inputs lock; };
    modules = [
      # Build the disk partitioning script using;
      # nix build -f builder.nix system.config.system.build.diskoScript
      (inputs.disko + "/module.nix")

      ./modules

      {
        _file = __curPos.file;
        proesmans.facts.hostName = "builder";
      }

      ./modules/personality/common.nix
      ./modules/personality/builder
    ];
  };
}
