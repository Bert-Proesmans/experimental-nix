#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#jose nixpkgs#tang --command nu --no-config-file

# The key files in directory. A hidden key (rotated out) starts with a dot and is skipped.
def key-files [directory: path]: nothing -> list<path> {
    ls --all $directory
        | where {|entry| $entry.type == "file" }
        | get name
        | where {|file| ($file | path parse).extension == "jwk" and not ($file | path basename | str starts-with ".") }
}

# Make the keys of tangd if there are none, and print the thumbprint of the signing key, which clients pin. Fails unless
# exactly one signing key is active. Safe to repeat.
#
# WARN; Assumes it runs as root, on the host or inside its nixos-enter.
#
# Environment:
#   TANG_DIRECTORY  the key directory of tangd
#   TANGD_KEYGEN    the tangd-keygen program of the tang package
@example "Make the keys of tangd and print the thumbprint of the signing key" "sudo tang-arm"
def main [] {
    let directory = $env.TANG_DIRECTORY
    ^install --directory --mode 0700 $directory
    if (key-files $directory | is-empty) {
        # NOTE; To stderr: stdout carries only the thumbprint.
        ^$env.TANGD_KEYGEN $directory | collect | print --stderr
    }
    # Only a signing key can verify.
    let signing_keys = key-files $directory | where {|key|
        (^jose jwk use --input $key --required --use verify --output /dev/null | complete).exit_code == 0
    }
    if ($signing_keys | length) != 1 {
        error make { msg: $"($directory) has ($signing_keys | length) active signing keys, expected 1: hide a rotated-out key by renaming it to start with a dot" }
    }
    print (^jose jwk thp --input ($signing_keys | first) --algorithm S256 | str trim)
}
