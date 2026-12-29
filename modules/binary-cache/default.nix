{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The public keys of the signers of this fleet. A host accepts store paths signed by one of them, also from an account
  # its nix daemon does not trust (maintainers/update.nu push).
  #
  # SEEALSO; modules/personality/builder, how to make and replace a key pair
  publicKeys = lib.filter (key: key != null) [
    # NOTE; Null until deploy.nu generates the key pair.
    (config.proesmans.facts.hosts.builder.secretPublicKeys.nix-signing-key or null)
    # TODO; Add the key of GitHub Actions once its workflows sign what they build.
  ];

  # The signers whose systems boot-system boots: all but this host itself.
  #
  # WARN; Keep the key of this host out: the builder account of builder could otherwise boot any system of builder that was
  # ever signed there. builder needs no signature for its own updates (maintainers/update.nu update).
  # NOTE; The other hosts accept the key of builder, so root on builder decides what they boot.
  # NOTE; Keys are named <signer>-<YYYYMMDDhhmmss>, so the prefix also matches the old key of this host in a rotation.
  bootSigners = lib.filter (key: !lib.hasPrefix "${config.networking.hostName}-" key) publicKeys;

  bootSystem = pkgs.writeNushellApplication {
    name = "boot-system";
    runtimeInputs = [
      config.nix.package # nix
      config.system.build.nixos-rebuild
      config.systemd.package # systemd-run, for nixos-rebuild
      pkgs.coreutils # cat, and test for nixos-rebuild
    ];
    runtimeEnv = {
      SYSTEM_HOST = config.networking.hostName;
      SIGNER_PUBLIC_KEYS = toString bootSigners;
    };
    text = builtins.readFile ./boot-system.nu;
  };
in
{
  # TODO; Add the binary cache to nix.settings.substituters once it is served, assumed at
  # https://storage.proesmans.eu/binary-cache. Sign when publishing to it.
  # NOTE(2026-12-21); It answers 404 for nix-cache-info. If it were a substituter now, every nix command that queries
  # the substituters would warn that it "does not appear to be a binary cache".
  nix.settings.trusted-public-keys = publicKeys;

  # Boots a system that another signer signed.
  # SEEALSO; maintainers/update.nu
  proesmans.deploy.helpers = [ bootSystem ];
}
