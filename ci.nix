# Build attributes using:
#   nix-instantiate ci.nix                  # evaluate only
#   nix-build ci.nix --no-out-link          # build all of it
#   nix-build ci.nix -A beta --no-out-link  # build one attribute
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
  # The live image for gale. Needs an aarch64 builder (binfmt emulation or a remote builder).
  bootstrap-aarch64 = build (
    import ./bootstrap.nix {
      inherit inputs;
      system = "aarch64-linux";
    }
  );
  toot = toplevel ./toot.nix;
  poot = toplevel ./poot.nix;
  # Also aarch64, same builder requirement.
  gale = toplevel ./gale.nix;
  # Not a host: nu-check and nu-lint over maintainers/*.nu, on the platform that builds it.
  maintainers =
    let
      hostPkgs = pkgs.${builtins.currentSystem};
    in
    hostPkgs.runCommand "maintainers-check"
      {
        nativeBuildInputs = [
          hostPkgs.nushell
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
