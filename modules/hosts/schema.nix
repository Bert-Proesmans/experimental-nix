{ lib, ... }:
let
  inherit (lib) types mkOption;

  service =
    { config, host, ... }:
    {
      options = {
        port = mkOption {
          type = types.port;
          description = "The port the service listens on.";
        };
        protocol = mkOption {
          type = types.enum [
            "tcp"
            "udp"
          ];
          default = "tcp";
          description = "The transport protocol of the port, which picks the firewall list it is opened in.";
        };
        scheme = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "ssh";
          description = "URI scheme of the service; without one the service has no uri.";
        };
        path = mkOption {
          type = types.str;
          default = "";
          example = "/health";
          description = "Appended to the uri, after the port.";
        };
        mdns = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "_ssh._tcp";
          description = "DNS-SD service type; the service is announced over mDNS (proesmans.dnssd) when set.";
        };
        exposure = mkOption {
          type = types.enum [
            "local"
            "lan"
          ];
          default = "lan";
          description = ''
            Who gets through the firewall once the host has booted.
            "local": the port stays closed, only programs on the host itself connect.
            "lan": the port is open to the network.
            WARN; "lan" opens the port on every interface, until facts describe the network interfaces.
            The initrd (the small system that runs before the disks unlock) has no firewall at all: anyone on the network
            reaches its services, like initrd-ssh, whatever this says.
          '';
        };
        uri = mkOption {
          type = types.nullOr types.str;
          readOnly = true;
          description = "<scheme>://<address>:<port><path> of the host, null without a scheme.";
          default =
            if config.scheme == null then
              null
            else
              "${config.scheme}://${host.address}:${toString config.port}${config.path}";
        };
      };
    };

  host =
    { name, config, ... }:
    {
      options = {
        hostname = mkOption {
          type = types.strMatching "[a-z][a-z0-9-]*";
          default = name;
          description = "The host name, by default the name of the personality folder.";
        };
        domain = mkOption {
          type = types.str;
          example = "home.arpa";
        };
        fqdn = mkOption {
          type = types.str;
          readOnly = true;
          description = "<hostname>.<domain>.";
          default = "${config.hostname}.${config.domain}";
        };
        address = mkOption {
          type = types.str;
          default = config.fqdn;
          example = "sn0000.vcn0000.oraclevcn.com";
          description = ''
            How other hosts reach this host, in the uri of its services: a DNS name or an IP address. The default is the
            fqdn; set it where that name does not resolve for the peers (the initrd of a peer resolves through DHCP and
            DNS only, no mDNS, no /etc/hosts).
          '';
        };
        site = mkOption {
          type = types.nullOr (types.strMatching "[a-z][a-z0-9-]*");
          default = null;
          example = "home";
          description = ''
            The network that the host lives on, an unlock group: an encrypted host unlocks from the booted tang servers
            of the other hosts with the same site (proesmans.unlock), and from no other. Null for a host that has no peers.
          '';
        };
        deploy = mkOption {
          type = types.enum [
            "none"
            "push"
            "substitute"
          ];
          default = "substitute";
          description = ''
            How deploy-host gets the software onto the host when it installs it (nixos-anywhere, on the bootstrap live image).
            "substitute": the host downloads what it can from the binary caches (the internet cache), the deploying host
            sends the rest. Good for a host far away.
            "push": the deploying host sends everything, the host downloads nothing. Good for a host with a fast link to
            the deploying host.
            "none": never deployed, like the live image itself.
          '';
        };
        encrypted = mkOption {
          type = types.bool;
          default = false;
          description = "Whether the root and the Nix store are on LUKS volumes that unlock over the network, see proesmans.unlock. Needs the disk layout (disko, luks) and a site.";
        };
        nics = mkOption {
          default = { };
          description = ''
            Network interfaces by name, as the machine names them. The addresses are reservations on the DHCP server of
            the network: they document, they do not configure the host (networkd keeps using DHCP).
          '';
          type = types.attrsOf (
            types.submodule {
              options = {
                mac = mkOption {
                  type = types.nullOr (types.strMatching "([0-9a-f]{2}:){5}[0-9a-f]{2}");
                  default = null;
                  description = ''
                    Generated, see discovered.json: the MAC address that `deploy-host` found, the permanent one, else the
                    current one when the driver reports no permanent address.
                  '';
                };
                ipv4 = mkOption {
                  type = types.listOf (types.strMatching "([0-9]{1,3}\\.){3}[0-9]{1,3}");
                  default = [ ];
                  example = [ "192.168.1.20" ];
                  description = "DHCP reservation(s) for this interface.";
                };
              };
            }
          );
        };
        virtualization = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "microsoft";
          description = "Generated, see discovered.json: what systemd-detect-virt reports, \"none\" on bare metal. Null until discovered.";
        };
        tangThumbprint = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = ''
            The fingerprint of the tang key of this host, so peers know they talk to the real tang server.
            Generated, see discovered.json: deploy-host makes or reads the key and records its fingerprint.
            Peers lock their disks to it when they bind. While it is null, the other hosts leave this host out.
          '';
        };
        services = mkOption {
          default = { };
          description = ''
            What the host serves, by name.
            Three names do extra work: "ssh" sets the port of openssh, "tang" runs a tang server so the host helps its
            domain unlock, "initrd-ssh" sets the port where the recovery passphrase is typed before the disks unlock.
            Any other name only gets what its exposure (firewall) and mdns (announcement) say.
          '';
          type = types.attrsOf (
            types.submoduleWith {
              modules = [ service ];
              specialArgs.host = config;
            }
          );
        };
      };
    };
in
{
  options.proesmans.hosts = mkOption {
    default = { };
    description = "Facts about every host, keyed by the name of its folder in modules/personality.";
    type = types.attrsOf (types.submodule host);
  };
}
