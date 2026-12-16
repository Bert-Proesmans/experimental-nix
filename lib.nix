{ inputs }:
# NOTE; Merging with lib.extend is discouraged upstream.
# SEEALSO; nixpkgs-upstream lib/default.nix
let
  packagesOverlay = pkgs: _: {
    writeNushellApplication = pkgs.callPackage ./write-nushell-application.nix { };
  };

  # NOTE; Overlays at initial construction time of 'pkgs' (aka nixpkgs evaluation) do not impact evaluation time, but
  # every overlay added on top requires a complete re-evaluation!
  # Here I'm trying to be clever and only inject if strictly necessary.
  overlayModule =
    {
      config,
      lib,
      options,
      ...
    }:
    {
      nixpkgs.overlays = lib.mkIf (
        options.nixpkgs.pkgs.isDefined -> !(config.nixpkgs.pkgs ? writeNushellApplication)
      ) [ packagesOverlay ];
    };
in
{
  inherit packagesOverlay;

  # lib.nixosSystem of the nixpkgs flake, for a non-flake checkout.
  nixosSystem =
    args:
    import (inputs.nixos + "/nixos/lib/eval-config.nix") (
      args
      // {
        system = null; # Deprecated
        pkgs = null; # Deprecated

        modules = [ overlayModule ] ++ (args.modules or [ ]);
      }
    );
}
