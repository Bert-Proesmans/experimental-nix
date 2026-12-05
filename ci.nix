# One derivation per host (the system toplevel), plus the tests. The builder host builds all of it for the `next` branch.
#   nix-instantiate ci.nix                # evaluate only
#   nix-build ci.nix --no-out-link        # build all hosts and tests
#   nix-build ci.nix -A beta --no-out-link  # build one host
{
  inputs ? (import ./lon.nix),
}:
let
  lib = import ./lib.nix { inherit inputs; };
  toplevel = host: (import host { inherit inputs; }).system.config.system.build.toplevel;
in
{
  beta = toplevel ./beta.nix;
  devlin = toplevel ./devlin.nix;
  builder = toplevel ./builder.nix;

  # Tests, as `name = <derivation>`; build one with `nix-build ci.nix -A tests.<name>`.
  # recurseForDerivations makes nix-build descend into the set.
  tests = {
    recurseForDerivations = true;

    # Production build-next unit, with --dryrun appended, and the unit that announces a build, against an impersonated
    # GitHub and Discord.
    build-next = lib.nixos.runTest (import ./tests/build-next.nix { inherit inputs lib; });

    # The notification socket and its delivery to Discord, against a fake Discord that can be told to fail.
    notify = lib.nixos.runTest (import ./tests/notify.nix { inherit inputs lib; });

    # Boot health: a generation that does not boot healthy reboots into the previous one (boot counting).
    health = lib.nixos.runTest (import ./tests/health.nix { inherit inputs lib; });

    # sops-nix with a TPM-sealed age identity (software TPM): sealing, boot, reboot, a copied credential on another TPM,
    # rotation of a secret, and the failure without a TPM.
    sops-tpm = lib.nixos.runTest (import ./tests/sops-tpm.nix { inherit inputs lib; });
  };
}
