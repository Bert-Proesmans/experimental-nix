# Read the facts of a host using;
# nix-instantiate --eval --strict --json --expr '(import ./modules/facts/facts.nix { }).bootstrap'
{
  inputs ? (import ../../lon.nix),
}:
let
  lib = import (inputs.nixos + "/lib");
in
(lib.evalModules {
  modules = [
    ./schema.nix
    {
      proesmans.facts.hosts = import ./read.nix {
        inherit lib;
        root = ../personality;
      };
    }
  ];
}).config.proesmans.facts.hosts
