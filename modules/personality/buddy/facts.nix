let
  host = "buddy.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  encrypted = true;
  # WARN; Assumes that the installed host takes over /var/lib/tailscale of buddy in the reference configuration, or gets
  # its address back in the Tailscale admin console. A new node gets another address.
  tailscaleAddress = "100.116.84.29";

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
