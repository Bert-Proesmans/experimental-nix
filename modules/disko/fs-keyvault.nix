{ config, lib, ... }:
let
  isRoot = volume: volume.type == "luks" && volume.name == "keys";

  dataKeys = lib.filter (key: key.role == "data") config.proesmans.encrypt.volumeKeys;
  installDataKeys = ''
    keys=$(mktemp --directory)
    mount --types ext4 /dev/mapper/keys "$keys"
    ${lib.concatMapStrings (
      key: "install --mode=0400 ${key.installerPath} \"$keys\"/${key.name}\n"
    ) dataKeys}
    umount "$keys"
    rmdir "$keys"
  '';

  luks =
    { config, ... }:
    {
      # The hook runs after disko made the file system on the keys volume.
      config.postCreateHook = lib.mkIf (config.key != null && isRoot config) installDataKeys;
    };
in
{
  proesmans.disko.extensions."luks.nix" = luks;
}
