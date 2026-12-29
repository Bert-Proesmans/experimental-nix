# Sends aarch64 derivations to gale. Everything else builds here, also while gale is off.
# SEEALSO; modules/personality/gale/remote-builder.nix, the server
{ config, ... }:
let
  inherit (config.proesmans.facts.hosts) gale;
in
{
  proesmans.secrets.gale-ssh-key.generate = "ssh-key";

  nix.distributedBuilds = true;
  # gale downloads what the binary caches have, instead of receiving it from here.
  nix.settings.builders-use-substitutes = true;
  # WARN; The results come back unchecked. Root on gale could plant a source that the x86 systems share, and builder
  # signs those.
  #
  # ERROR; "cannot add path .. because it lacks a signature by a trusted key"
  # gale deleted an earlier result that the build needs, and only accepts it back signed. Sign it using;
  # sudo nix store sign --key-file /run/keys/nix-signing-key <path>
  nix.buildMachines = [
    {
      hostName = "gale";
      protocol = "ssh-ng";
      systems = [ "aarch64-linux" ];
      sshUser = "nix-ssh";
      sshKey = config.proesmans.secrets.gale-ssh-key.path;
      maxJobs = 1; # A build already uses both cores
      supportedFeatures = [ "big-parallel" ];
    }
  ];

  # NOTE; The name of the site leads to gale from home. Another host behind that name fails the check of the host key.
  programs.ssh.extraConfig = ''
    Host gale
      HostName ${gale.services.https.host}
      Port ${toString gale.services.ssh.port}
      HostKeyAlias ${gale.services.ssh.host}
      ConnectTimeout 10
  '';
}
