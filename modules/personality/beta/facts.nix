let
  host = "beta.beta.proesmans.eu";
in
{
  domain = "beta.proesmans.eu";
  encrypted = true;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
