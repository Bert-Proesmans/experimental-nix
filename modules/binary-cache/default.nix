{ ... }:
let
  # The public keys of the signers of this fleet. A host accepts a store path signed by one of them, from the binary
  # cache and from an account its nix daemon does not trust.
  #
  # SEEALSO; modules/personality/builder, how to make and replace a key pair
  publicKeys = [
    # TODO; Add the key of builder once its key pair is made, and the one of GitHub Actions once its workflows sign what
    # they build.
  ];
in
{
  # TODO; Add the binary cache to nix.settings.substituters once it is served, assumed at
  # https://storage.proesmans.eu/binary-cache.
  # NOTE(2026-12-21); It answers 404 for nix-cache-info. If it were a substituter now, every nix command that queries
  # the substituters would warn that it "does not appear to be a binary cache".
  nix.settings.trusted-public-keys = publicKeys;
}
