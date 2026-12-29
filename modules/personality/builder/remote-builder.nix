# Lets build-next build gale, on gale.
# SEEALSO; modules/personality/gale/remote-builder.nix, the server
{ config, ... }:
let
  inherit (config.proesmans.facts.hosts) gale;
  key = config.proesmans.secrets.gale-ssh-key;
in
{
  # Make the key pair using;
  # maintainers/deploy.nu generate-secrets builder
  proesmans.secrets.gale-ssh-key.generate = "ssh-key";

  # WARN; Don't put gale in nix.buildMachines. Nix doesn't verify the results that come back, so root on gale could
  # replace a download shared by the x86 systems, which builder signs! In a remote store the results stay on gale.
  systemd.services.build-next = {
    secrets = [ key.name ];
    environment.GALE_STORE = "ssh-ng://nix-ssh@gale?ssh-key=%d/${key.name}";
  };

  # NOTE; The name of the site leads to gale from home. Another host behind that name fails the check of the host key.
  programs.ssh.extraConfig = ''
    Host gale
      HostName ${gale.services.https.host}
      Port ${toString gale.services.ssh.port}
      HostKeyAlias ${gale.services.ssh.host}
      ConnectTimeout 10
  '';
}
