#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#util-linux nixpkgs#tang --command nu --no-config-file

# Run a program as the user of the gate, which then owns what it makes.
#
# WARN; Keep root out of this directory: the user of the gate could put a link there, and root would follow it.
def --wrapped as-gate [
    ...argv: string # The program and its arguments
] {
    $in | ^setpriv --reuid $env.GATE_USER --regid $env.GATE_USER --clear-groups --no-new-privs -- ...$argv
}

# Make the tang keys that open a host if there are none, and print their advertisement, which the host binds to. Safe to
# repeat.
#
# Reads the name of the host from stdin.
#
# WARN; Whoever knows the advertisement can make the gate send messages. Keep it out of the repository.
#
# Environment:
#   GATE_KEYS_DIRECTORY  one key directory per host
#   GATE_USER            the user that the gate runs as
#   TANGD                the tangd program of the tang package
#   TANGD_KEYGEN         the tangd-keygen program of the tang package
@example "Make the keys that open buddy and print their advertisement" "'buddy' | sudo unlock-gate-arm"
def main [] {
    let input = ^cat | str trim
    # The name becomes a path.
    if $input !~ '\A[a-z][a-z0-9-]*\z' {
        error make { msg: "expected the name of a host on stdin" }
    }
    let directory = $env.GATE_KEYS_DIRECTORY | path join $input
    as-gate install --directory --mode 0700 $directory
    if (glob ($directory | path join "*.jwk") | is-empty) {
        # NOTE; To stderr: stdout carries only the advertisement.
        as-gate $env.TANGD_KEYGEN $directory | collect | print --stderr
    }
    let response = "GET /adv HTTP/1.1\r\n\r\n" | as-gate $env.TANGD $directory | collect
    # The body follows the first empty line.
    let advertisement = $response | split row --number 2 "\r\n\r\n" | last | from json
    print ($advertisement | to json --raw)
}
