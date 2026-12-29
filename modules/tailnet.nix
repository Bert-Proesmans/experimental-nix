{ config, lib, ... }:
let
  cfg = config.proesmans.tailnet;
  self = config.proesmans.facts.self;
  stateRoot = config.proesmans.ephemeral.stateRoot;
in
{
  options.proesmans.tailnet.enable = lib.mkEnableOption "the tailnet, the private network between the sites (Tailscale)";

  config = lib.mkIf cfg.enable {
    warnings =
      lib.optional (self.tailscaleAddress == null)
        "proesmans.tailnet: ${self.hostname} has no tailscaleAddress in its facts.nix, so its peers leave it out. Read it on the joined host with: tailscale ip --4";

    proesmans.secrets.tailscale-auth-key = {
      rotate = "Tailscale admin console: Settings > Keys, revoke the auth key of ${self.hostname}, Generate auth key (one-off, pre-approved)";
    };

    services.tailscale = {
      enable = true;
      openFirewall = true;
      disableTaildrop = true;
      disableUpstreamLogging = true;
      # NOTE; The first start joins with it, and the state directory keeps the node key from then on.
      # WARN; The node key expires, after 180 days by default, and the spent one-off key cannot renew it. Disable key
      # expiry of the machine in the Tailscale admin console.
      authKeyFile = config.proesmans.secrets.tailscale-auth-key.path;
      # NOTE; Keeps tailscaled from adding firewall rules. Its own rules accept everything from the tailnet, ahead of the
      # NixOS firewall. Without them, the exposure of a service (modules/facts) decides.
      #
      # At login, before the first connection
      extraUpFlags = [ "--netfilter-mode=off" ];
      # At every start, for a host that joined without the flag
      extraSetFlags = [ "--netfilter-mode=off" ];
    };
    systemd.services.tailscaled-autoconnect = {
      secrets = [ config.proesmans.secrets.tailscale-auth-key.name ];
      # NOTE; Joining fails while the servers of Tailscale are unreachable, and nixpkgs never tries it again.
      # WARN; The boot check (modules/health) passes a host that keeps failing to join.
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = 60;
      };
    };

    # Loaded before the kernel module lock (modules/personality/common.nix).
    boot.kernelModules = [ "tun" ];

    # WARN; A host that loses this directory needs a new auth key, and joins as a new node with another address.
    preservation.preserveAt = lib.mkIf (stateRoot != null) {
      ${stateRoot}.directories = [
        {
          directory = "/var/lib/tailscale";
          mode = "0700";
        }
      ];
    };
  };
}
