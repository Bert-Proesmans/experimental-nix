{ config, lib, ... }:
{
  options = {
    name = lib.mkOption {
      # NOTE; Like the secret names of deploy.nu: the name is a file name, and a leading - would make it an option.
      type = lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_-]*";
      description = "The name of the key: the file name of its age file, and of its copy on the keys volume.";
    };
    generate = lib.mkOption {
      type = lib.types.enum [
        "passphrase"
        "hex"
      ];
      description = "passphrase: random letters and digits, length is the number of characters. hex: random bytes as lowercase hex, length is the number of bytes.";
    };
    length = lib.mkOption {
      type = lib.types.ints.positive;
      description = "The characters of a passphrase, or the bytes of a hex key.";
    };
    installerPath = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "/tmp/${config.name}";
      description = "Where disko reads the key on the installer.";
    };
  };
}
