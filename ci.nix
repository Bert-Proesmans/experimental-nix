# Evaluate every attribute using;
# nix-instantiate ci.nix
#
# Build all of it using;
# nix-build ci.nix --no-out-link
#
# Build one attribute using;
# nix-build ci.nix -A beta --no-out-link
{
  inputs ? (import ./lon.nix),
}:
let
  system = builtins.currentSystem;

  # NOTE; Evaluating nixpkgs dominates the evaluation time, so the hosts share one instance.
  # WARN; A host configuration adding its own overlays (nixpkgs.overlays) triggers a re-evaluation of nixpkgs!
  pkgs = import inputs.nixos {
    localSystem = { inherit system; };
    # NOTE; No cross-compilation: nixpkgs.pkgs skips the platform checks of the nixpkgs module, so nothing else would notice.
    crossSystem = null;
    # NOTE; Empty, like the nixpkgs module passes it: without config, nixpkgs reads $NIXPKGS_CONFIG or
    # ~/.config/nixpkgs/config.nix of whoever evaluates, and the hosts would differ from their own build.
    config = { };
    overlays = [ (import ./lib.nix { inherit inputs; }).packagesOverlay ];
  };
  inherit (pkgs) lib;

  extend = host: (host.system.extendModules { modules = [ { nixpkgs.pkgs = pkgs; } ]; }).config;

  hosts = lib.filterAttrs (_: host: host.system.config.nixpkgs.hostPlatform.system == system) (
    lib.mapAttrs (_: file: import file { inherit inputs; }) {
      beta = ./beta.nix;
      buddy = ./buddy.nix;
      builder = ./builder.nix;
      devlin = ./devlin.nix;
      gale = ./gale.nix;
      nous = ./nous.nix;
      poot = ./poot.nix;
      toot = ./toot.nix;
    }
  );
in
lib.mapAttrs (_: host: (extend host).system.build.toplevel) hosts
// {
  bootstrap = (extend (import ./bootstrap.nix { inherit inputs system; })).system.build.isoImage;
  # Not a host: nu-check and nu-lint over maintainers/*.nu.
  maintainers =
    pkgs.runCommand "maintainers-check"
      {
        nativeBuildInputs = [
          pkgs.unstable.nushell # Runs the scripts of writeNushellApplication
          pkgs.nu-lint
        ];
      }
      ''
        for file in ${./maintainers}/*.nu; do
          file="$file" nu --no-config-file --commands 'nu-check --debug $env.file'
          nu-lint "$file"
        done
        touch $out
      '';
}
