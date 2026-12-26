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
  lib = import ./lib.nix { inherit inputs; };

  # One nixpkgs evaluation per platform, shared by the hosts: evaluating nixpkgs dominates the evaluation time.
  # WARN; A host configuration adding its own overlays (nixpkgs.overlays) triggers a re-evaluation of nixpkgs!
  pkgs =
    builtins.mapAttrs
      (
        system: _:
        import inputs.nixos {
          localSystem = { inherit system; };
          # Empty, like the nixpkgs module passes it: without config, nixpkgs reads $NIXPKGS_CONFIG or
          # ~/.config/nixpkgs/config.nix of whoever evaluates, and the hosts would differ from their own build.
          config = { };
          overlays = [ lib.packagesOverlay ];
        }
      )
      {
        x86_64-linux = null;
        aarch64-linux = null;
      };
  sharedPkgs =
    { config, ... }:
    {
      nixpkgs.pkgs = pkgs.${config.nixpkgs.hostPlatform.system};
    };

  build =
    host: (host.system.extendModules { modules = [ sharedPkgs ]; }).config.system.build.toplevel;
  toplevel = file: build (import file { inherit inputs; });
in
{
  beta = toplevel ./beta.nix;
  devlin = toplevel ./devlin.nix;
  builder = toplevel ./builder.nix;
  nous = toplevel ./nous.nix;
  bootstrap = toplevel ./bootstrap.nix;
  # Not a host: nu-check and nu-lint over maintainers/*.nu, on the platform that builds it.
  maintainers =
    let
      hostPkgs = pkgs.${builtins.currentSystem};
    in
    hostPkgs.runCommand "maintainers-check"
      {
        nativeBuildInputs = [
          hostPkgs.unstable.nushell # Runs the scripts of writeNushellApplication
          hostPkgs.nu-lint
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
