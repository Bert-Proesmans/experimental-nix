let
  host = "beta.beta.proesmans.eu";
in
{
  domain = "beta.proesmans.eu";
  encrypted = true;

  # WARN; Make the first copy of the photos before this is filled in.
  # SEEALSO; modules/personality/beta/backup.nix, how to
  #
  # TODO; Fill in once beta has joined the tailnet, using;
  # tailscale ip --4
  # Until then beta pulls no backups.
  tailscaleAddress = null;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
