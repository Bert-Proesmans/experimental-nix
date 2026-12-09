{ lib, ... }:
let
  inherit (lib) types mkOption;

  service =
    { ... }:
    {
      options = {
        scheme = mkOption {
          type = types.str;
          example = "ssh";
          description = "The URI scheme of the service.";
        };
        host = mkOption {
          type = types.str;
          example = "beta.local";
          description = ''
            The name or number other hosts use to reach the service: a DNS name, an mDNS name (<hostname>.local), an IPv4
            address or an IPv6 address, bare (no brackets). Consumers shape it for their own use, like the brackets around an
            IPv6 address in a uri.
            A DNS name works when the DNS server from DHCP knows the host (an OCI VCN does). A peer that is still unlocking
            (in its initrd) only has DNS and mDNS, no /etc/hosts.
          '';
        };
        port = mkOption {
          type = types.port;
          description = "The port the service listens on.";
        };
        path = mkOption {
          type = types.str;
          default = "";
          example = "/health";
          description = "The path of the service, after the port in a uri.";
        };
        protocol = mkOption {
          type = types.enum [
            "tcp"
            "udp"
          ];
          default = "tcp";
          description = "The transport protocol of the port, which picks the firewall list it is opened in.";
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
            WARN; The initrd has no firewall: anyone on the network reaches its services, whatever this says.
          '';
        };
        allow = mkOption {
          type = types.listOf types.str;
          default = [ ];
          example = [ "192.168.1.0/24" ];
          description = ''
            Networks (CIDR) the clients of the service come from, for a service that filters by address. tang admits them
            on top of loopback and link-local IPv6 (proesmans.encrypt.unlock.allow).
          '';
        };
      };
    };

  host =
    { name, ... }:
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
        encrypted = mkOption {
          type = types.bool;
          default = false;
          description = "Whether the host encrypts its disks, which then unlock at boot over the network (proesmans.encrypt).";
        };
        nics = mkOption {
          default = { };
          description = ''
            Network interfaces by name, as the machine names them. They document, they do not configure the host
            (networkd keeps using DHCP).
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
          type = types.nullOr (types.strMatching "[A-Za-z0-9_-]{43}"); # base64url SHA-256 (jose jwk thp --algorithm S256)
          default = null;
          description = ''
            The thumbprint of the tang signing key of this host, which peers pin when they bind. While null, peers leave
            this host out.
            Generated, see discovered.json: deploy.nu makes or reads the key.
          '';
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
            Two names do extra work: "ssh" sets the port of openssh, "tang" runs a tang server so the host helps its
            domain unlock.
            Any other name only gets what its exposure (firewall) and mdns (announcement) say.
          '';
          type = types.attrsOf (types.submodule service);
        };
      };
    };
in
{
  options.proesmans.facts.hosts = mkOption {
    default = { };
    description = "Facts about every host, keyed by the name of its folder in modules/personality.";
    type = types.attrsOf (types.submodule host);
  };
}
