{ sources, lock, ... }:
{
  nix.settings = {
    connect-timeout = 5;
    log-lines = 25;
    experimental-features = [
      "nix-command"
      "flakes"
    ];
  };

  # Pin `nixpkgs` in the registry to the exact source this system was built from.
  nix.registry.nixpkgs.to = {
    type = "path";
    path = sources.nixos;
    narHash = lock.sources.nixos.hash;
  };
}
