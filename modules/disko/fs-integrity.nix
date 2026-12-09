{ lib, pkgs, ... }:
let
  integritysetup = lib.getExe' pkgs.cryptsetup "integritysetup";
  mapperName = lib.removePrefix "/dev/mapper/";

  ## The extension of the disko filesystem type: format and open the dm-integrity device below it
  #
  filesystem =
    { config, device, ... }:
    let
      name = mapperName config.device;
      key = config.integrityKey;
      # integritytab derives the HMAC key length from the size of the key file, so the format uses that length.
      keySize = if key.generate == "hex" then key.length * 2 else key.length;
      # WARN; After an unclean shutdown, bitmap mode recalculates the tags of the regions its bitmap marks dirty, with the
      # key. Superblock and bitmap are not authenticated: an offline writer can mark regions dirty and have its own data
      # signed at the next activation. The kernel guards against that in journal and direct mode only, so an activation
      # with a dirty bitmap needs to be manually verified!
      # SEEALSO; modules/integrity/nix-store.nix
      args = lib.concatStringsSep " " (
        [
          "--integrity hmac-sha256" # Keyed tag per sector
          "--integrity-key-file ${key.installerPath}"
          "--integrity-key-size ${toString keySize}" # bytes
        ]
        ++ {
          journal = [ ]; # Default
          bitmap = [ "--integrity-bitmap-mode" ];
          direct = [ "--integrity-no-journal" ];
        }
        .${config.integrityMode}
      );
      open = ''
        if [ ! -e /dev/mapper/${name} ]; then ${integritysetup} open ${args} ${device} ${name}; fi
      '';
    in
    {
      options = {
        integrityMode = lib.mkOption {
          type = lib.types.enum [
            "journal"
            "bitmap"
            "direct"
          ];
          default = "journal"; # Crash safe: data and tags are written twice
          description = "How the dm-integrity device keeps tags and data consistent across a crash; the `mode=` of integritytab(5).";
        };
        integritySectorSize = lib.mkOption {
          type = lib.types.enum [
            512
            1024
            2048
            4096
          ];
          default = 4096;
          description = "The sector size of the dm-integrity device in bytes, one tag per sector. Set at format.";
        };
        integrityKey = lib.mkOption {
          type = lib.types.nullOr (lib.types.submodule ./volume-key.nix);
          default = null;
          description = "The data key of the dm-integrity device below this file system, whose device is then /dev/mapper/<name>. See proesmans.encrypt.volumeKeys.";
        };
        # NOTE; disko does not hand options that start with _ to its scripts.
        _integrityDevice = lib.mkOption {
          internal = true;
          readOnly = true;
          default = device;
          description = "The device that holds the dm-integrity device: the one the parent gives.";
        };
      };
      # NOTE; The dump guard mirrors disko's own `cryptsetup isLuks` check. The format keeps the default full wipe: HMAC
      # volumes must not use recalculation.
      config = lib.mkIf (key != null) {
        preCreateHook = ''
          if ! ${integritysetup} dump ${device} >/dev/null 2>&1; then
            ${integritysetup} format --batch-mode ${args} --sector-size ${toString config.integritySectorSize} ${device}
          fi
          ${open}
        '';
        preMountHook = open;
      };
    };
in
{
  proesmans.disko.extensions."filesystem.nix" = filesystem;
}
