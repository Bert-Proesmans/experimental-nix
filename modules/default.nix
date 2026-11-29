# Reusable configuration, either self-fabricated or a summary on top of upstream NixOS modules.
# Nothing in here may be specific to a single host; that belongs in ../personality/<host>.
{
  imports = [
    ./locale-be.nix
    ./nix-settings.nix
    ./openssh.nix
    ./oomd.nix
    ./resolved-mdns.nix
    ./sudo.nix
  ];
}
