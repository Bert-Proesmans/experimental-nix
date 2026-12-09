{ ... }:
{
  imports = [
    ./deploy.nix
    ./dnssd.nix
    ./encrypt
    ./ephemeral.nix
    ./facts
    ./hyper-v.nix
    ./nss-resolve.nix
    ./oom.nix
    ./secrets
    ./ssh.nix
  ];
}
