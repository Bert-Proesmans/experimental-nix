{ lib, root }:
let
  folders = lib.filterAttrs (
    name: type: type == "directory" && builtins.pathExists (root + "/${name}/facts.toml")
  ) (builtins.readDir root);

  # discovered.json is written by deploy-host. A value set in both files must be equal, else evaluation fails.
  read =
    name: _:
    lib.mkMerge (
      [ (lib.importTOML (root + "/${name}/facts.toml")) ]
      ++ lib.optional (builtins.pathExists (root + "/${name}/discovered.json")) (
        lib.importJSON (root + "/${name}/discovered.json")
      )
    );
in
lib.mapAttrs read folders
