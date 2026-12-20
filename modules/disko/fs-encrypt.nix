{ config, lib, ... }:
let
  keyOption = lib.mkOption {
    type = lib.types.nullOr (lib.types.submodule ./volume-key.nix);
    default = null;
    description = "The key of this volume, see proesmans.encrypt.volumeKeys.";
  };

  luks =
    { config, ... }:
    {
      options.key = keyOption;
      config = lib.mkIf (config.key != null) {
        passwordFile = config.key.installerPath;
      };
    };
in
{
  proesmans.disko.extensions = {
    "luks.nix" = luks;
  };
}
