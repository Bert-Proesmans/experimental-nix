let
  host = "devlin.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
