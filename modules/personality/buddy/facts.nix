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
}
