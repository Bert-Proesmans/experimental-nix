{ ... }:
{
  imports = [
    ./deploy.nix
    ./disko
    ./ephemeral.nix
    ./facts
    ./hyper-v.nix
    ./mdns
    ./nss-resolve.nix
    ./oom.nix
    ./secrets
    ./ssh.nix
  ];
}
