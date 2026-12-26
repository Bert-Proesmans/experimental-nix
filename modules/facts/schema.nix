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
            The name or number other hosts use to reach the service: a DNS name, an mDNS name or a bare IP address (an IPv6
            address without brackets). A peer in its initrd resolves only DNS and mDNS, no /etc/hosts.
            A DNS name works when the DNS server from DHCP knows the host (an OCI VCN does).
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
            "tailnet"
          ];
          default = "lan";
          description = ''
            Who gets through the firewall once the host has booted.
            "local": the port stays closed, only programs on the host itself connect.
            "lan": the port is open to the network.
            "tailnet": the port is open to the members of the tailnet only (proesmans.tailnet).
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
            on top of loopback (modules/encrypt/unlock/server.nix).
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
            How the software reaches the host.
            "substitute": the host downloads what the binary caches have, the deploying host sends the rest.
            "push": the deploying host sends everything.
            "none": never deployed, like the live image.
          '';
        };
        encrypted = mkOption {
          type = types.bool;
          default = false;
          description = "Whether the host encrypts its disks (proesmans.encrypt).";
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
            Whether the machine has a TPM 2.0 (/dev/tpmrm0): its host private key, which decrypts its secrets
            (modules/secrets), is sealed to it, and deploy.nu checks the installer for one.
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
        secretPublicKeys = mkOption {
          type = types.attrsOf types.str;
          default = { };
          example = {
            nix-signing-key = "builder-20261221:J3gEHgWCQA7NKmcoKOVeUEdTSg7T67C3WxCGiB9BlxY=";
          };
          description = ''
            The public keys of the key pairs deploy.nu generated for proesmans.secrets of this host, by secret name; the
            host reads them as proesmans.secrets.<name>.publicKey, its peers here.
            Generated, see discovered.json: deploy.nu records them when it generates the key pair.
          '';
        };
        tailscaleAddress = mkOption {
          type = types.nullOr (types.strMatching "100(\\.[0-9]{1,3}){3}"); # 100.64.0.0/10
          default = null;
          example = "100.64.0.10";
          description = ''
            The IPv4 address of the host in the tailnet (proesmans.tailnet). While null, peers leave this host out of
            what they run over the tailnet.
            Tailscale assigns it when the host first joins; read it there with `tailscale ip --4`.
          '';
        };
        services = mkOption {
          default = { };
          description = ''
            What the host serves, by name.
            Two names do extra work: "ssh" sets the port of openssh, "tang" runs a tang server so the host helps its
            peers unlock.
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
