# NOTE; Keep the function form: the facts option reads a plain attribute set as config, where imports is unknown.
{ ... }:
{
  imports = [ (import ../../oci/facts.nix { number = "3"; }) ];

  # TODO; Fill in once gale has joined the tailnet, using;
  # tailscale ip --4
  # Until then buddy pulls no backups from gale, and refuses its login for the media.
  tailscaleAddress = null;

  # Nginx serves the pictures to the internet, tls-termination.nix.
  # WARN; The security list of the VCN filters in front of the host: open both ports there too.
  # TODO; Set ipv6Suffix = "443" on both when the site moves here.
  # The AAAA record then brings every visitor with IPv6.
  services.http = {
    port = 80;
    scheme = "http";
    host = "pictures.proesmans.eu";
  };
  services.https = {
    port = 443;
    scheme = "https";
    host = "pictures.proesmans.eu";
  };
}
