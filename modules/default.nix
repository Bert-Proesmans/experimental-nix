{ ... }:
{
  imports = [
    ./binary-cache
    ./deploy.nix
    ./disko
    ./encrypt
    ./ephemeral.nix
    ./facts
    ./health
    ./hyper-v.nix
    ./integrity
    ./mdns
    ./notify
    ./nss-resolve.nix
    ./oom.nix
    ./secrets
    ./ssh.nix
    ./tailnet.nix
  ];
}
