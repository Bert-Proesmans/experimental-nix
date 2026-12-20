#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#jose nixpkgs#tang --command nu --no-config-file

# Make the keys of tangd if there are none, and print the thumbprint of the signing key, which clients pin. Safe to
# repeat.
#
# Assumes it runs as root, on the host or inside its nixos-enter.
#
# Environment:
#   TANG_DIRECTORY  the key directory of tangd
#   TANGD_KEYGEN    the tangd-keygen program of the tang package

# The key files in directory. A hidden key (rotated out) starts with a dot and is skipped.
def key-files [directory: path]: nothing -> list<path> {
    ls --all $directory
        | where type == file
        | get name
        | where {|file| ($file | path parse).extension == "jwk" and not ($file | path basename | str starts-with ".") }
}

@example "Make the keys of tangd and print the thumbprint" "sudo tang-arm"
def main [] {
    let directory = $env.TANG_DIRECTORY
    ^install --directory --mode=0700 $directory
    if (key-files $directory | is-empty) {
        # NOTE; To stderr: stdout carries only the thumbprints.
        ^$env.TANGD_KEYGEN $directory o> /dev/stderr
    }
    # Only the signing key can verify.
    let signing_keys = key-files $directory | where {|key|
        (^jose jwk use --input $key --required --use verify --output /dev/null | complete).exit_code == 0
    }
    for key in $signing_keys {
        print (^jose jwk thp --input $key --algorithm S256 | str trim)
    }
}
