# One derivation per host (the system toplevel). The builder host builds all of it for the `next` branch.
#   nix-instantiate ci.nix                # evaluate only
#   nix-build ci.nix --no-out-link        # build all hosts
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
  bootstrap = toplevel ./bootstrap.nix;
}
