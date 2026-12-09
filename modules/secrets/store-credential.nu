#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#systemd nixpkgs#coreutils --command nu --no-config-file

# Store the secret on stdin as the systemd credential <name>, then restart the running units that need its new value.
#
# Environment:
#   CREDENTIAL_STORE           the directory of the credentials
#   CREDENTIAL_KEY             the --with-key of systemd-creds encrypt
#   CREDENTIAL_UNITS           JSON: the units to restart after each credential changes, by credential name
#   SYSTEMD_CREDENTIAL_SECRET  the key of --with-key=host, which systemd-creds makes when it is missing

# The credential name in input, which deploy.nu passes as an argument of a root helper: anything but these characters
# could leave the store, and a leading - would make it an option. Returns the capture, never its raw input, so only
# validated text flows on.
def parse-name [input: string]: nothing -> string {
    let matches = $input | parse --regex '^(?<name>[A-Za-z0-9_][A-Za-z0-9_-]*)$'
    if ($matches | length) != 1 {
        error make { msg: $"a credential name is letters, digits, - and _, and does not start with -: got '($input)'" }
    }
    $matches | first | get name
}

def main [input: string] {
    # NOTE; Before any path is built from it: the catch below removes $new.
    let name = parse-name $input
    let file = $env.CREDENTIAL_STORE | path join $name
    let new = $"($file).new"
    try {
        ^install --directory --mode=0755 ($env.SYSTEMD_CREDENTIAL_SECRET | path dirname)
        # 0700 directory: files inside are private however systemd-creds creates them.
        ^install --directory --mode=0700 $env.CREDENTIAL_STORE
        ^systemd-creds encrypt $"--with-key=($env.CREDENTIAL_KEY)" $"--name=($name)" - $new
        # NOTE; A round trip proves the key works on this machine; the plaintext only crosses a pipe to wc.
        let size = ^systemd-creds decrypt $"--name=($name)" $new - | ^wc --bytes | str trim | into int
        if $size == 0 {
            error make { msg: $"($name) is empty or does not decrypt" }
        }
        ^chmod 0600 $new
        ^mv --force $new $file
        # NOTE; A unit decrypts its credentials when it starts: restart the running units that need the new value.
        # systemctl ignores the request in the installer chroot.
        let units = $env.CREDENTIAL_UNITS | from json | get --optional $name | default []
        if ($units | is-not-empty) {
            ^systemctl try-restart -- ...$units
        }
    } catch {|error|
        rm --force $new
        print --stderr $"deploy-store-credential: ($error.msg)"
        exit 1
    }
}
