{ config, lib, ... }:
let
  cfg = config.proesmans.encrypt;
  self = config.proesmans.facts.self;

  # The copy of a data key on the keys volume.
  keyFile = key: "${cfg.keysDirectory}/${key.name}";
  isRoot = volume: volume.type == "luks" && volume.name == "keys";
  keyed = lib.filter (volume: (volume.key or null) != null) config.proesmans.disko.volumes;
  volumeKeys =
    map (volume: volume.key // { role = if isRoot volume then "root" else "data"; }) keyed
    ++ map (device: device.key // { role = "data"; }) (
      lib.attrValues config.proesmans.integrity.devices
    );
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
      {
        assertion = lib.all (
          key:
          key.name != "host-key"
          && !lib.elem key.name (lib.mapAttrsToList (_: secret: secret.name) config.proesmans.secrets)
        ) volumeKeys;
        message = "proesmans.encrypt.volumeKeys: ${self.hostname} names a key like a proesmans.secrets entry or host-key: they share modules/personality/${self.hostname}/secrets/<name>.age.";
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
