# NOTE; Keep the function form: the facts option reads a plain attribute set as config, where imports is unknown.
{ ... }:
{
  imports = [ (import ../../oci/facts.nix { number = "2"; }) ];
}
