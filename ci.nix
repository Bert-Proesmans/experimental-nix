# One derivation per host (the system toplevel), plus the tests. The builder host builds all of it for the `next` branch.
#   nix-instantiate ci.nix                # evaluate only
#   nix-build ci.nix --no-out-link        # build all hosts and tests
#   nix-build ci.nix -A beta --no-out-link  # build one host
{
  inputs ? (import ./lon.nix),
}:
let
  toplevel = host: (import host { inherit inputs; }).system.config.system.build.toplevel;
in
{
  beta = toplevel ./beta.nix;
  devlin = toplevel ./devlin.nix;
  builder = toplevel ./builder.nix;

  # Tests, as `name = <derivation>`; build one with `nix-build ci.nix -A tests.<name>`.
  # Example: `smoke = lib.nixos.runTest { ... }` (see lib.nixos in lib.nix).
  # recurseForDerivations makes nix-build descend into the set.
  tests = {
    recurseForDerivations = true;
  };
}
