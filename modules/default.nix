{ ... }:
{
  imports = [
    ./deploy
    ./dnssd.nix
    ./facts
    ./hyper-v.nix
    ./nss-resolve.nix
    ./oom.nix
    ./secrets
    ./ssh.nix
  ];
}
