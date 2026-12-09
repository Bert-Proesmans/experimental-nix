{ config, lib, ... }:
let
  keyOption = lib.mkOption {
    type = lib.types.nullOr (lib.types.submodule ./volume-key.nix);
    default = null;
    description = "The key of this volume, see proesmans.encrypt.volumeKeys.";
  };
  # The copy of a data key on the keys volume.
  keyFile = key: "${config.proesmans.encrypt.keysDirectory}/${key.name}";

  luks =
    { config, ... }:
    {
      options.key = keyOption;
      config = lib.mkIf (config.key != null) {
        passwordFile = config.key.installerPath;
      };
    };
  zfs_fs =
    { config, ... }:
    {
      options.key = keyOption;
      config = lib.mkIf (config.key != null) {
        options = {
          encryption = lib.mkDefault "aes-256-gcm";
          keyformat = if config.key.generate == "hex" then "hex" else "passphrase";
          keylocation = "file://${config.key.installerPath}";
        };
        # NOTE; zfs-load-keys loads the key in the initrd, before seal-vault closes the keys volume.
        postCreateHook = ''
          zfs set keylocation=file://${keyFile config.key} ${lib.escapeShellArg config._name}
        '';
      };
    };
in
{
  proesmans.disko.extensions = {
    "luks.nix" = luks;
    "zfs_fs.nix" = zfs_fs;
  };
}
