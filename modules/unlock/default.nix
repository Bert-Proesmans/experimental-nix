# NON-GOAL; resisting an attacker who can extract keys from the ESP, the initrd, memory or a running peer.
{ config, lib, ... }:
let
  cfg = config.proesmans.unlock;
in
{
  imports = [
    ./server.nix
    ./client.nix
  ];

  options.proesmans.unlock.mdns = lib.mkOption {
    type = lib.types.bool;
    default = false;
    internal = true;
    description = "Set by server.nix and client.nix: the booted system speaks mDNS on its links, and the initrd of a client as well.";
  };

  # GOTCHA; mDNS needs a yes from resolved AND from networkd for the link, and networkd says no by default.
  # Set as a plain value: networkConfig rejects mkDefault. modules/dnssd does the same, the two agree.
  options.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.networkConfig = lib.mkIf cfg.mdns { MulticastDNS = true; };
      }
    );
  };

  config = lib.mkIf cfg.mdns {
    # The initrd shares resolved.conf with this system (boot.initrd.services.resolved). Its stub sends .local to mDNS and
    # the rest to DNS; curl asks the stub.
    services.resolved.enable = true;
    services.resolved.settings.Resolve.MulticastDNS = lib.mkDefault true;
    networking.firewall.allowedUDPPorts = [ 5353 ];
  };
}
