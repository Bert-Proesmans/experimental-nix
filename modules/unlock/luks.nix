# content = import ../../unlock/luks.nix "cryptroot" { type = "filesystem"; ... };
name: content: {
  type = "luks";
  inherit name content;
  # The random recovery passphrase, the root key of proesmans.unlock.volumeKeys, uploaded by maintainers/deploy.nu
  # (nixos-anywhere --disk-encryption-keys).
  passwordFile = "/tmp/luks-recovery.key";
  # pbkdf2 instead of argon2id: argon2id can use up to half the RAM of the machine that formats, too much for the 1 GB of an
  # OCI VM.Standard.E2.1.Micro when the initrd opens the volume. pbkdf2 is safe here because every passphrase is 256 random
  # bits, never typed by a human. clevis uses pbkdf2 for its own keyslot too.
  extraFormatArgs = [
    "--pbkdf"
    "pbkdf2"
  ];
  settings = {
    allowDiscards = true;
    # Keep asking for the passphrase: the default of 3 tries drops into the emergency shell of the initrd.
    crypttabExtraOpts = [ "tries=0" ];
  };
}
