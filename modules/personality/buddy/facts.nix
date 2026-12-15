let
  host = "buddy.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  encrypted = true;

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
}
