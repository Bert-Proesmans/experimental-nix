{ lib, root }:
let
  folders = lib.filterAttrs (
    name: type: type == "directory" && builtins.pathExists (root + "/${name}/facts.nix")
  ) (builtins.readDir root);

  # discovered.json is written by deploy.nu.
  # WARN; A value set in both files must be equal, else evaluation fails.
  read =
    name: _:
    lib.mkMerge (
      [ (import (root + "/${name}/facts.nix")) ]
      ++ lib.optional (builtins.pathExists (root + "/${name}/discovered.json")) (
        lib.importJSON (root + "/${name}/discovered.json")
      )
    );
in
lib.mapAttrs read folders
