{ config, lib, ... }:
let
  self = config.proesmans.hosts.${config.proesmans.host};
  exposedPorts =
    protocol:
    lib.mapAttrsToList (_: service: service.port) (
      lib.filterAttrs (
        _: service: service.exposure == "lan" && service.protocol == protocol
      ) self.services
    );
in
{
  imports = [ ./schema.nix ];

  options.proesmans.host = lib.mkOption {
    type = lib.types.enum (lib.attrNames config.proesmans.hosts);
    description = "The folder in modules/personality whose facts.toml describes this system; set by the <host>.nix entrypoint.";
  };

  config = {
    proesmans.hosts = import ./read.nix {
      inherit lib;
      root = ../personality;
    };

    networking.hostName = self.hostname;
    networking.domain = self.domain;

    # The firewall rules below open the port, per the exposure of the service.
    services.openssh.ports = lib.mkIf (self.services ? ssh) [ self.services.ssh.port ];
    services.openssh.openFirewall = lib.mkIf (self.services ? ssh) false;

    networking.firewall.allowedTCPPorts = exposedPorts "tcp";
    networking.firewall.allowedUDPPorts = exposedPorts "udp";

    proesmans.dnssd.services = lib.mapAttrs (_: service: {
      type = service.mdns;
      inherit (service) port;
    }) (lib.filterAttrs (_: service: service.mdns != null) self.services);
  };
}
