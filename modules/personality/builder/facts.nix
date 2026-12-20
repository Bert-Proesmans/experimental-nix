let
  host = "builder.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  deploy = "push";
  tpm = true;
  encrypted = false;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
