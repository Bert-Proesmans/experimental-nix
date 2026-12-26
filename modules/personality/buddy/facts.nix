let
  host = "buddy.alpha.proesmans.eu";
  # WARN; Assumes that the installed host takes over /var/lib/tailscale of buddy in the reference configuration, or gets
  # its address back in the Tailscale admin console. A new node gets another address.
  tailscaleAddress = "100.116.84.29";
in
{
  domain = "alpha.proesmans.eu";
  encrypted = true;
  inherit tailscaleAddress;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };

  # Armed by deploy.nu; the thumbprint is in discovered.json.
  services.tang = {
    port = 7654;
    # TODO; Fill in the CIDR of the home LAN, where the clients of this tang server come from.
    allow = [
      "192.168.0.0/16"
      "fe80::/10" # IPv6 link-local
    ];
    scheme = "http";
    inherit host;
  };

  # Receives the backups of gale, backup.nix.
  services.zrepl = {
    port = 8888;
    scheme = "tcp";
    host = tailscaleAddress;
    exposure = "tailnet"; # zrepl knows its clients by their tailnet address
  };
}
