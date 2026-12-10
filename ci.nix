# Build attributes using:
#   nix-instantiate ci.nix                  # evaluate only
#   nix-build ci.nix --no-out-link          # build all of it
#   nix-build ci.nix -A beta --no-out-link  # build one attribute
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
  nous = toplevel ./nous.nix;
  bootstrap = toplevel ./bootstrap.nix;
  # Not a host: the provisioning script, built so that CI runs its nu-check and lint.
  deploy = import ./deploy { inherit inputs; };
}
