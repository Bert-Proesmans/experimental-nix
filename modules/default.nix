# Reusable configuration, either self-fabricated or a summary on top of upstream NixOS modules.
# Nothing in here may be specific to a single host; that belongs in ./personality/<host>.
# Modules that are opt-in (./oomd.nix, ./openssh.nix) are imported explicitly by the host.
{
  imports = [ ];
}
