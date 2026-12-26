#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#rage nixpkgs#systemd --command nu --no-config-file

# Store the host private key, with which the host decrypts its secrets at boot. Reads the age private key from stdin.
#
# Environment:
#   HOST_KEY_FILE  where to store it
#   HOST_KEY_TPM   1 seals it to the TPM of this machine, 0 stores it as it is
@example "Store the host private key of this host" "open --raw host-key | sudo deploy-store-host-key"
def main [] {
    let file = $env.HOST_KEY_FILE
    let partial_file = $"($file).new"
    umask rwx------ # Only root may read the key, also before the chmod
    ^install --directory --mode 0700 ($file | path dirname)
    try {
        # NOTE; rage-keygen refuses a truncated key, so a lost connection keeps the stored one. Reading the sealed key
        # back also proves that this TPM opens it.
        if $env.HOST_KEY_TPM == "1" {
            ^systemd-creds encrypt --with-key tpm2 --name host-key - $partial_file
            # WARN; Keep collect, because without it a decrypt that fails after writing the key goes unnoticed.
            ^systemd-creds decrypt --name host-key $partial_file - | collect | ^rage-keygen -y o> /dev/null
        } else {
            # WARN; Keep cat, because `open /dev/stdin` reopens the file as root, also one that builder may not read.
            ^cat o> $partial_file
            ^rage-keygen -y $partial_file o> /dev/null # -y: derive the public key
        }
        ^chmod 0400 $partial_file
        ^mv --force $partial_file $file
    } finally {
        rm --force $partial_file
    }
}
