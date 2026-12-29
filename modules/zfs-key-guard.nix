# syncoid pulls refuse a snapshot that brings a new encryption key.
#
# WARN; ZFS keeps one key per dataset, wrapped with the passphrase, and every raw receive replaces it. A snapshot sent
# after `zfs change-key` makes every older copy unreadable with the old key. Setting the same passphrase again also
# makes new key data, and so does a restore at the source.
#
# Keep the old copies with the old key using;
# sudo zfs rename <target> <name outside of the backups>
# The next pull makes a full copy. Nothing prunes the renamed one.
#
# WARN; The old key opens none of the copies after this, the oldest included.
# Test the new key, then accept it using;
# ssh <source host> sudo zfs load-key -n -L file://<path of the key> <encryption root of source>
# ssh <source host> sudo zfs send --raw -I @<newest snapshot on both hosts> <source>@<newest snapshot> |
#   ssh <target host> sudo zfs receive <target>
{ lib, pkgs, ... }:
let
  receiveSameKey = pkgs.writeShellApplication {
    name = "zfs-receive-same-key";
    # NOTE; Takes zfs and zstream from the PATH of syncoid: the booted system, which matches the kernel module.
    text = ''
      # NOTE; hdrtype is 1 for a single snapshot. The equal payloadlen leaves no room for a second key.
      key_of() {
        zstream dump 2>/dev/null | grep --text --extended-regexp 'hdrtype|payloadlen|DSL_CRYPTO_|keyformat|pbkdf2' || true
      }

      target="''${!#}"
      # The key sits in the first 2K of a stream. A longer header is cut off, and refused.
      start=$(head --bytes=16K | base64)
      incoming=$(base64 --decode <<< "$start" | key_of)
      if [[ "$incoming" != *"hdrtype = 1"*DSL_CRYPTO_MASTER_KEY* ]]; then
        echo "<3>$target refused the pull: no raw stream of one snapshot, or the connection broke. Try again first" >&2
        exit 1
      fi
      # Without a target there are no copies to lose.
      if [[ "$(zfs list "$target" 2>&1)" != *"dataset does not exist"* ]]; then
        # NOTE; zfs send may log "Broken pipe", because only the start of its stream is read.
        # NOTE; Hidden property 'prevsnap' is the newest snapshot, listing all snapshots is slow (~2.5s at 700 snapshots).
        # REF; https://github.com/openzfs/zfs/blob/zfs-2.4.5/module/zfs/dsl_dataset.c#L2699
        newest=$(zfs get -H -o value prevsnap "$target")
        if [ "$incoming" != "$(zfs send --raw "$newest" | head --bytes=16K | key_of)" ]; then
          echo "<3>$target refused the pull: it brings a new encryption key, or the old one set again. The copies here still open with the old key. Follow modules/zfs-key-guard.nix to keep them, or to accept the new key" >&2
          exit 1
        fi
      fi
      { base64 --decode <<< "$start"; cat; } | zfs receive "$@"
    '';
  };
in
{
  services.syncoid = {
    package = pkgs.sanoid.overrideAttrs {
      postPatch = ''
        substituteInPlace syncoid --replace-fail \
          '$targetsudocmd $zfscmd receive $recvoptions' '${lib.getExe receiveSameKey} $recvoptions'
      '';
    };
    localTargetAllow = [ "send:raw" ]; # Reads the present key, in encrypted form
    # WARN; Any filter makes syncoid send every snapshot in a stream of its own, each with a key to check.
    commonArgs = [ "--include-snaps=autosnap_" ]; # Snapshots of sanoid
  };
}
