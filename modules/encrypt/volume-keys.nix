{ config, lib, ... }:
let
  cfg = config.proesmans.encrypt;
  self = config.proesmans.facts.self;

  keyOption = lib.mkOption {
    type = lib.types.nullOr (lib.types.submodule ./volume-key.nix);
    default = null;
    description = "The key of this volume, see proesmans.encrypt.volumeKeys.";
  };
  # The copy of a data key on the keys volume.
  keyFile = key: "${cfg.keysDirectory}/${key.name}";
  isRoot = volume: volume.type == "luks" && volume.name == "keys";

  ## The extensions of the disko types: disko formats with the installer copy, the boot opens with the keys volume
  #
  luks =
    { config, ... }:
    {
      options.key = keyOption;
      config = lib.mkIf (config.key != null) {
        passwordFile = config.key.installerPath;
        # The hook runs after disko made the file system on the keys volume.
        postCreateHook = lib.mkIf (isRoot config) installDataKeys;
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

  ## The keys, collected from the disko layout
  #
  keyed = lib.filter (volume: (volume.key or null) != null) cfg.diskoVolumes;
  volumeKeys =
    map (volume: volume.key // { role = if isRoot volume then "root" else "data"; }) keyed
    ++ map (device: device.key // { role = "data"; }) (lib.attrValues cfg.integrity);
  dataKeys = lib.filter (key: key.role == "data") volumeKeys;
  installDataKeys = ''
    keys=$(mktemp --directory)
    mount --types ext4 /dev/mapper/keys "$keys"
    ${lib.concatMapStrings (
      key: "install --mode=0400 ${key.installerPath} \"$keys\"/${key.name}\n"
    ) dataKeys}
    umount "$keys"
    rmdir "$keys"
  '';
in
{
  options.proesmans.encrypt = {
    volumeKeys = lib.mkOption {
      readOnly = true;
      default = volumeKeys;
      description = ''
        The keys of the volumes of this host with their role, collected from the disko layout. root: the key of the LUKS
        volume named keys, typed in the initrd when no tang server answers. data: on the keys volume as
        <keysDirectory>/<name>, opens another volume during boot.
      '';
    };
    zfsEncryptionRoots = lib.mkOption {
      readOnly = true;
      default = map (volume: volume._name) (lib.filter (volume: volume.type == "zfs_fs") keyed);
      description = ''
        The disko zfs_fs volumes with a key, as <pool>/<dataset>: the boot imports their pools and loads their keys. ZFS
        mounts the datasets at their mountpoint property, NixOS fileSystems has no entry for them.
      '';
    };
  };

  config = {
    proesmans.encrypt.diskoExtensions = {
      "luks.nix" = luks;
      "zfs_fs.nix" = zfs_fs;
    };

    assertions = [
      {
        assertion = lib.allUnique (map (key: key.name) volumeKeys);
        message = "proesmans.encrypt.volumeKeys: ${self.hostname} names a key twice.";
      }
      {
        assertion =
          lib.length (lib.filter (key: key.role == "root") volumeKeys) == (if self.encrypted then 1 else 0);
        message = "proesmans.encrypt.volumeKeys: ${self.hostname} needs a key on its LUKS volume named keys when it is encrypted, and none otherwise.";
      }
      {
        assertion = self.encrypted || volumeKeys == [ ];
        message = "proesmans.encrypt.volumeKeys: ${self.hostname} is not encrypted, but data keys live on the keys volume.";
      }
    ];

    # NOTE; Merges with the entry of disko. Not disko's settings.keyFile: disko formats with that path when it is set,
    # and it does not exist on the installer.
    boot.initrd.luks.devices = lib.listToAttrs (
      map (volume: lib.nameValuePair volume.name { keyFile = keyFile volume.key; }) (
        lib.filter (volume: volume.type == "luks" && !isRoot volume) keyed
      )
    );
  };
}
