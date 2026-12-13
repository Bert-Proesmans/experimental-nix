let
  host = "bootstrap.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  deploy = "none";

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
