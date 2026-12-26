{ ... }:
{
  imports = [
    ./binary-cache
    ./build-next
    ./deploy.nix
    ./disko
    ./encrypt
    ./ephemeral.nix
    ./facts
    ./health
    ./hyper-v.nix
    ./integrity
    ./lock-kernel-modules.nix
    ./mdns
    ./notify
    ./nss-resolve.nix
    ./oom.nix
    ./secrets
    ./ssh.nix
    ./tailnet.nix
  ];
}
