#!/usr/bin/env nix
#! nix shell nixpkgs#nushell --command nu --no-config-file

# Remove the systemd credential <name> from CREDENTIAL_STORE, the directory of the credentials.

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
    rm --force ($env.CREDENTIAL_STORE | path join (parse-name $input))
}
