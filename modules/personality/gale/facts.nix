# NOTE; Keep the function form: the facts option reads a plain attribute set as config, where imports is unknown.
{ ... }:
{
  imports = [ (import ../../oci/facts.nix { number = "3"; }) ];

  # TODO; Fill in once gale has joined the tailnet, using;
  # tailscale ip --4
  # Until then buddy pulls no backups from gale, and refuses its login for the media.
  tailscaleAddress = null;
}
