{ config, lib, ... }:
let
  cfg = config.proesmans.mdns;
in
{
  imports = [ ./dnssd.nix ];

  options.proesmans.mdns.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Speak mDNS on every network link of the booted system: resolve and answer .local names.";
  };

  # NOTE; resolved speaks mDNS on a link only when both resolved.conf and the network unit of that link allow it, and a
  # network unit allows it only when it sets MulticastDNS: set it on every network unit.
  #
  # WARN; A plain value, because networkConfig rejects mkDefault. A unit opts out with
  # `networkConfig = lib.mkForce { ... }`, which replaces the whole networkConfig of that unit.
  options.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.networkConfig = lib.mkIf cfg.enable { MulticastDNS = true; };
      }
    );
  };

  config = {
    services.resolved.enable = lib.mkIf cfg.enable true;
    services.resolved.settings.Resolve.MulticastDNS = lib.mkDefault cfg.enable;
    networking.firewall.allowedUDPPorts = lib.optional cfg.enable 5353; # mDNS
  };
}
