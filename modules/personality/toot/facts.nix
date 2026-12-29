# NOTE; Keep the function form: the facts option reads a plain attribute set as config, where imports is unknown.
{ ... }:
{
  imports = [ (import ../../oci/facts.nix { number = "1"; }) ];

  # TODO; Enable when the unlock bot exists on Discord, then store its token using;
  # maintainers/deploy.nu edit-secret toot discord-unlock-bot
  #
  # services.unlock-gate = {
  #   port = 7655;
  #   scheme = "http";
  #   # WARN; The LUKS header of every host that unlocks through this gate holds this name. After a change, run
  #   # deploy.nu update-unlock for each of them.
  #   host = "unlock.omega.proesmans.eu";
  # };
}
