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
          description = ''
            The DNS domain of the host.
          '';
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
          example = "beta.local";
          description = ''
            The name or number other hosts use to reach this host. The uri of its services is built from it.
            A DNS name, an mDNS name (<hostname>.local) or an IPv4 address. Not an IPv6 address: the uri would lack the
            brackets around it.
            By default the fqdn, which works when the DNS server from DHCP knows the host (an OCI VCN does).
            Set it when the other hosts can't find that name.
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
            How deploy.nu gets the software onto the host when it installs it (nixos-anywhere, on the bootstrap live image).
            "substitute": the host downloads what it can from the binary caches (the internet cache), the deploying host
            sends the rest. Good for a host far away.
            "push": the deploying host sends everything, the host downloads nothing. Good for a host with a fast link to
            the deploying host.
            "none": never deployed, like the live image itself.
          '';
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
                    Generated, see discovered.json: the MAC address that `deploy.nu` found, the permanent one, else the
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
        tpm = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Whether the machine has a TPM 2.0 (/dev/tpmrm0): its credentials are sealed with host+tpm2 instead of host
            (modules/secrets), and deploy.nu checks the installer for one.
          '';
        };
        sshHostPublicKeys = mkOption {
          type = types.listOf (types.strMatching "[a-z0-9@.-]+ [A-Za-z0-9+/]+=*");
          default = [ ];
          example = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI…" ];
          description = ''
            The public sshd host keys, <type> <base64>.
            Generated, see discovered.json: deploy.nu makes them before the install and pins later ssh sessions to them.
          '';
        };
        services = mkOption {
          default = { };
          description = ''
            What the host serves, by name.
            One name does extra work: "ssh" sets the port of openssh.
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
