let
  host = "nous.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  deploy = "push";
  # No LUKS and no tang fact (modules/encrypt).
  encrypted = false;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };

  # WARN; no authentication (services.code-server.auth = "none"): assumes the host sits on an isolated network.
  services.code-server = {
    port = 4444;
    scheme = "http";
    inherit host;
  };
}
