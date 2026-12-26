{ config, lib, ... }:
let
  cfg = config.proesmans.tailnet;
  self = config.proesmans.facts.self;
  stateRoot = config.proesmans.ephemeral.stateRoot;
in
{
  options.proesmans.tailnet.enable = lib.mkEnableOption ''
    the membership of the tailnet, the private network between the sites (Tailscale). A host joins it with its auth key,
    and its peers reach it at the fact tailscaleAddress'';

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
      useRoutingFeatures = "none";
      disableTaildrop = true;
      disableUpstreamLogging = true;
      # NOTE; Only the first start uses it, because the state directory keeps the node key from then on.
      authKeyFile = config.proesmans.secrets.tailscale-auth-key.path;
    };
    systemd.services.tailscaled-autoconnect.secrets = [
      config.proesmans.secrets.tailscale-auth-key.name
    ];

    # NOTE; Tailscaled adds its firewall rules once it has logged in, possibly after the kernel module lock
    # (modules/lock-kernel-modules.nix).
    boot.kernelModules = [
      "tun"
      "nft_chain_nat"
      "xt_mark"
      "xt_MASQUERADE"
    ];

    # WARN; A host that loses this directory joins as a new node with another address.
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
