let
  host = "devlin.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  deploy = "push";
  # No LUKS in filesystems.nix.
  encrypted = false;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
