# REF; https://www.freedesktop.org/software/systemd/man/latest/systemd.dnssd.html
# REF; https://github.com/Bert-Proesmans/a-box/blob/master/archive/systemd-dnssd.nix
{ config, lib, ... }:
let
  cfg = config.proesmans.dnssd;
  announces = cfg.services != { };
  etcPath = name: "systemd/dnssd/${name}.dnssd";
in
{
  options.proesmans.dnssd.services = lib.mkOption {
    default = { };
    description = "Services announced by systemd-resolved, one dnssd file each.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          hostname = lib.mkOption {
            type = lib.types.str;
            default = "%H";
            description = "Instance name of the announced service, systemd specifiers are expanded.";
          };
          type = lib.mkOption {
            type = lib.types.str;
            example = "_ssh._tcp";
          };
          subType = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
          };
          port = lib.mkOption {
            type = lib.types.port;
          };
        };
      }
    );
  };

  # NOTE; mDNS needs a yes from both resolved and networkd for a link, and networkd says no by default: say yes on every
  # network unit.
  #
  # WARN; Plain value, because networkConfig rejects mkDefault. A unit opts out with `networkConfig = lib.mkForce { ... }`.
  options.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.networkConfig = lib.mkIf announces { MulticastDNS = true; };
      }
    );
  };

  config = lib.mkIf announces {
    environment.etc = lib.mapAttrs' (
      name: svc:
      lib.nameValuePair (etcPath name) {
        text = ''
          [Service]
          Name=${svc.hostname}
          Type=${svc.type}
          ${lib.optionalString (svc.subType != null) "SubType=${svc.subType}\n"}Port=${toString svc.port}
        '';
      }
    ) cfg.services;

    services.resolved.enable = true;
    networking.firewall.allowedUDPPorts = [ 5353 ]; # mDNS
    systemd.services.systemd-resolved = lib.mkIf config.services.resolved.enable {
      reloadTriggers = lib.mapAttrsToList (
        name: _: config.environment.etc.${etcPath name}.source
      ) cfg.services;
    };
  };
}
