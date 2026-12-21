#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#nix nixpkgs#nixos-rebuild-ng nixpkgs#systemd nixpkgs#coreutils --command nu --no-config-file

# Make a NixOS system in the store of this host the system of its next boot. Runs as root.
#
# Reads JSON from stdin: { system: <the store path of the system> }
#
# WARN; The builder account runs this with sudo and chooses the input, and every account can add paths to the store:
# what boots here must carry the signature of another signer of the fleet, else that account is root.
# NOTE; An older system of this host that a signer signed passes too, so the account can downgrade the host.
#
# Environment:
#   SYSTEM_HOST          the name of this host
#   SIGNER_PUBLIC_KEYS   the public keys of the other signers of the fleet, separated by spaces

# The store path in input. Returns the capture, never its raw input, so only validated text flows on.
#
# WARN; Keep nixos-system in the pattern: a signer signs every path it builds, also the sources it downloads. Strangers
# write the content of those, and only the name of a path, which the signature covers, tells that it is a system.
def parse-system-path [input: string]: nothing -> string {
    let matches = $input | parse --regex '^(?<path>/nix/store/[0-9a-z]{32}-nixos-system-[A-Za-z0-9+._-]+)$'
    if ($matches | length) != 1 {
        error make { msg: $"the system is a store path like /nix/store/<hash>-nixos-system-<host>-<version>, got '($input)'" }
    }
    let system = $matches | first | get path
    # NOTE; A store path can be a symlink to anywhere. Only the nix daemon writes to the store, so nobody can swap one in
    # after this check.
    if ($system | path type) != "dir" {
        error make { msg: $"($system) is not a directory in the store of this host" }
    }
    $system
}

# Fail unless a signer of the fleet signed the system.
#
# NOTE; The signature covers the hash of the system and the names of the store paths it refers to. The nix daemon guards
# their content: from an account it does not trust, it takes a path only signed or content-addressed.
def check-signature [system: string] {
    # WARN; nix store verify trusts a content-addressed path without a signature, and `nix-store --add` makes one of any
    # directory. A system that nix built is not content-addressed.
    let info = ^nix --extra-experimental-features nix-command path-info --json --json-format 1 $system | from json
    if ($info | values | first | get ca) != null {
        error make { msg: $"($system) was added to the store, not built: it carries no signature to check" }
    }
    # NOTE; Only the keys of the fleet: the nix daemon also trusts cache.nixos.org, which signs the systems of the NixOS
    # tests. --sigs-needed 1 also refuses an unsigned system that this host built itself.
    let verify = (^nix --extra-experimental-features nix-command store verify --no-contents --sigs-needed 1
        --option trusted-public-keys $env.SIGNER_PUBLIC_KEYS $system | complete)
    if $verify.exit_code != 0 {
        error make { msg: $"no signer of the fleet signed ($system): ($verify.stderr | str trim)" }
    }
}

# Fail unless the system is one of this host.
def check-host [system: string] {
    let system_host = open --raw ($system | path join etc hostname) | str trim
    if $system_host != $env.SYSTEM_HOST {
        error make { msg: $"($system) is the system of '($system_host)', not of ($env.SYSTEM_HOST)" }
    }
}

def main [] {
    let input: record<system: string> = open --raw /dev/stdin | from json --strict
    let system = parse-system-path $input.system
    check-signature $system
    check-host $system
    # NOTE; nixos-rebuild sets the system profile first and runs the pre-switch checks after. Run before it, a refused
    # system stays out of the boot menu and out of the rollback.
    # SEEALSO; modules/deploy.nix, which links pre-switch-checks into the system
    run-external ($system | path join pre-switch-checks) $system "boot"
    ^nixos-rebuild boot --store-path $system
}
