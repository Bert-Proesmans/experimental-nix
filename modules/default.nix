{ ... }:
{
  imports = [
    ./build-next
    ./deploy.nix
    ./dnssd.nix
    ./encrypt
    ./ephemeral.nix
    ./facts
    ./health
    ./hyper-v.nix
    ./lock-kernel-modules.nix
    ./notify
    ./nss-resolve.nix
    ./oom.nix
    ./secrets
    ./ssh.nix
  ];
}
