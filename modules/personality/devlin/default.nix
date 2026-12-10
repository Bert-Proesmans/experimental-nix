{
  config,
  inputs,
  lib,
  lock,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
    ../vscode-server.nix
    (inputs.home-manager + "/nixos")
  ];

  system.stateVersion = "26.05";

  # Interactive host: leave room for the editor and the shell next to a build.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "50%";
    MemoryMax = "70%";
  };

  # The system nixpkgs (nixos, release 26.11, same as the home-manager branch) and the per-user profile instead of
  # ~/.nix-profile.
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;
  home-manager.verbose = true;
  home-manager.users.bert-proesmans = ./bert-proesmans-home.nix;

  # Development wants the latest packages, so `nixpkgs` follows the channel that lon tracks for the unstable pin (the
  # nixos-unstable branch) instead of the stable source this system was built from (common.nix). Nix fetches the channel
  # head on use and caches it for tarball-ttl.
  nix.registry.nixpkgs.to = lib.mkForce {
    type = "tarball";
    url = lock.sources.nixpkgs.origin;
  };
  # The legacy commands (nix-shell -p, <nixpkgs>) resolve through the same registry.
  nix.nixPath = lib.mapAttrsToList (name: _: "${name}=flake:${name}") config.nix.registry;

  services.openssh = {
    enable = true;
    # Remote development; editors use sftp for file transfers.
    allowSFTP = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      # Editors tunnel through port forwarding.
      AllowTcpForwarding = "yes";
      # Use the client's git/ssh keys on this host.
      AllowAgentForwarding = "yes";
      AllowStreamLocalForwarding = "no";
      X11Forwarding = false;
    };
  };
}
