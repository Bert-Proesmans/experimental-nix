{ config, lib, ... }:
let
  self = config.proesmans.facts.self;
  exposedPorts =
    exposure: protocol:
    lib.mapAttrsToList (_: service: service.port) (
      lib.filterAttrs (
        _: service: service.exposure == exposure && service.protocol == protocol
      ) self.services
    );
  # WARN; Assumes the hosts of the same domain share a link: mDNS is link-local.
  peers = lib.filter (host: host.domain == self.domain && host.hostname != self.hostname) (
    lib.attrValues config.proesmans.facts.hosts
  );
  mdnsServices =
    host: lib.filter (service: lib.hasSuffix ".local" service.host) (lib.attrValues host.services);
  answersMdns = mdnsServices self != [ ];
  asksMdns = lib.any (host: mdnsServices host != [ ]) peers;
in
{
  imports = [ ./schema.nix ];

  options.proesmans.facts = {
    hostName = lib.mkOption {
      type = lib.types.enum (lib.attrNames config.proesmans.facts.hosts);
      description = "The folder in modules/personality whose facts.nix describes this system; set by the <host>.nix entrypoint.";
    };
    self = lib.mkOption {
      type = lib.types.raw;
      readOnly = true;
      default = config.proesmans.facts.hosts.${config.proesmans.facts.hostName};
      defaultText = lib.literalExpression "config.proesmans.facts.hosts.\${config.proesmans.facts.hostName}";
      description = "The facts of this system: the entry of proesmans.facts.hosts that proesmans.facts.hostName names.";
    };
  };

  config = {
    proesmans.facts.hosts = import ./read.nix {
      inherit lib;
      root = ../personality;
    };

    networking.hostName = self.hostname;
    networking.domain = self.domain;

    # NOTE; The firewall rules below open the port, per the exposure of the service.
    services.openssh.ports = lib.mkIf (self.services ? ssh) [ self.services.ssh.port ];
    services.openssh.openFirewall = lib.mkIf (self.services ? ssh) false;

    networking.firewall.allowedTCPPorts = exposedPorts "lan" "tcp";
    networking.firewall.allowedUDPPorts = exposedPorts "lan" "udp";
    networking.firewall.interfaces = lib.mkIf config.proesmans.tailnet.enable {
      ${config.services.tailscale.interfaceName} = {
        allowedTCPPorts = exposedPorts "tailnet" "tcp";
        allowedUDPPorts = exposedPorts "tailnet" "udp";
      };
    };

    proesmans.dnssd.services = lib.mapAttrs (_: service: {
      type = service.mdns;
      inherit (service) port;
    }) (lib.filterAttrs (_: service: service.mdns != null) self.services);

    proesmans.mdns.enable = lib.mkIf (answersMdns || asksMdns) true;
    proesmans.mdns.initrd.enable = lib.mkIf (config.boot.initrd.network.enable && asksMdns) true;
    assertions = map (service: {
      assertion = service.host == "${self.hostname}.local";
      message = "proesmans.facts: ${self.hostname} serves at the mDNS name ${service.host}, but resolved answers for its host name only: ${self.hostname}.local.";
    }) (mdnsServices self);
  };
}
