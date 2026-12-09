# The network unlock of the keys volume (../vault.nix): an encrypted host asks the tang servers of its domain for its key
# from the initrd (./client.nix), a host with a tang fact answers (./server.nix).
{ config, lib, ... }:
let
  cfg = config.proesmans.encrypt.unlock;
in
{
  imports = [
    ./client.nix
    ./server.nix
  ];

  options.proesmans.encrypt.unlock.mdns = lib.mkOption {
    type = lib.types.bool;
    default = false;
    internal = true;
    description = "Set by server and client: the booted system speaks mDNS on its links.";
  };

  # WARN; mDNS needs a yes from resolved AND from networkd for the link, and networkd says no by default.
  # Set as a plain value: networkConfig rejects mkDefault.
  #
  # SEEALSO; modules/dnssd.nix does the same, the two agree.
  options.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.networkConfig = lib.mkIf cfg.mdns { MulticastDNS = true; };
      }
    );
  };

  config = lib.mkIf cfg.mdns {
    # NOTE; The initrd shares resolved.conf with this system (boot.initrd.services.resolved). Its stub sends .local to
    # mDNS and the rest to DNS; curl asks the stub.
    services.resolved.enable = true;
    services.resolved.settings.Resolve.MulticastDNS = lib.mkDefault true;
    networking.firewall.allowedUDPPorts = [ 5353 ]; # mDNS
  };
}
