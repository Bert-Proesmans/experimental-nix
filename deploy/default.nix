#   nix-build deploy --no-out-link    # build (nu-check and nu-lint run as part of the build)
#   ./result/bin/deploy-host --help   # run it from the repository root
{
  inputs ? (import ../lon.nix),
}:
let
  pkgs = import inputs.nixos { };
  # Post-quantum keys (`rage-keygen --pq`) need rage 0.13, which only the nixpkgs pin has; every age operation goes through rage.
  # ASSUMPTION; the nixos pin has rage < 0.13 (26.11 ships 0.12.1). Take the nixos one when this guard fails.
  rage =
    assert pkgs.lib.versionOlder pkgs.rage.version "0.13";
    (import inputs.nixpkgs { }).rage;
  writeNushellApplication = pkgs.callPackage ../write-nushell-application.nix { };
in
writeNushellApplication {
  name = "deploy-host";
  runtimeInputs = [
    pkgs.bash
    pkgs.nixos-anywhere
    pkgs.nix
    pkgs.openssh
    rage
    pkgs.sops
    pkgs.sshpass
    pkgs.coreutils
  ];
  text = builtins.readFile ./deploy.nu;
}
