#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#nix nixpkgs#nixos-rebuild-ng nixpkgs#systemd nixpkgs#coreutils --command nu --no-config-file

# Fail unless another signer of the fleet signed the system.
#
# WARN; The builder account runs boot-system as root and chooses the system, and every account can add paths to the
# store. Without this check, that account is root.
# NOTE; Every signed system of this host passes, also an older one.
def assert-signature [system: string] {
    # WARN; nix store verify trusts a content-addressed path without a signature, and any account can make one of a
    # directory with `nix-store --add`. A system that nix built is not content-addressed.
    # NOTE; The paths the system refers to need no check, because the signature covers their names.
    let info = ^nix --extra-experimental-features nix-command path-info --json --json-format 1 $system | from json
    if ($info | values | first | get ca) != null {
        error make --unspanned { msg: $"($system) was added to the store, not built: it carries no signature to check" }
    }
    # NOTE; Only the keys of the fleet, because the nix daemon also trusts cache.nixos.org, which signs the systems of the
    # NixOS tests. --sigs-needed 1 also refuses an unsigned system that this host built itself.
    # WARN; Keep secret-key-files empty: nix store verify also trusts the key pairs in it. On a host that sets it, the
    # nix daemon signs every build, so the host would boot what any of its accounts built.
    let verify = (^nix --extra-experimental-features nix-command store verify --no-contents --sigs-needed 1
        --option trusted-public-keys $env.SIGNER_PUBLIC_KEYS --option secret-key-files "" $system | complete)
    if $verify.exit_code != 0 {
        error make --unspanned { msg: $"no signer of the fleet signed ($system): ($verify.stderr | str trim)" }
    }
}

def assert-host [system: string] {
    let system_host = open --raw ($system | path join "etc" "hostname") | str trim
    if $system_host != $env.SYSTEM_HOST {
        error make --unspanned { msg: $"($system) is the system of '($system_host)', not of ($env.SYSTEM_HOST)" }
    }
}

# Start a NixOS system from the store of this host at the next reboot. Runs as root.
#
# Reads JSON from stdin: { system: <the store path of the system> }
#
# Environment:
#   SYSTEM_HOST          the name of this host
#   SIGNER_PUBLIC_KEYS   the public keys of the other signers of the fleet, separated by spaces
@example "Boot beta into a signed system in its store, on beta" "{ system: '/nix/store/<hash>-nixos-system-beta-<version>' } | to json --raw | sudo boot-system"
def main [] {
    # WARN; Keep cat, which reads the open stdin. `open /dev/stdin` opens the file behind it again as root, and the JSON
    # parse error prints its start: builder could read a file of root.
    let input: record<system: string> = ^cat | from json --strict
    # WARN; Keep resolving to the real path, because builder could point a symlink at another system after the checks.
    let system = $input.system | path expand --strict
    # NOTE; Only a whole store path: a signed path can hold a folder that looks like a system, eg in unpacked sources.
    if ($system | path dirname) != "/nix/store" {
        error make --unspanned { msg: $"($system) is not a store path of this host" }
    }
    assert-signature $system
    assert-host $system
    # NOTE; nixos-rebuild sets the system profile before the pre-switch checks. The checks of nixpkgs let boot pass.
    # SEEALSO; maintainers/update.nu
    ^nixos-rebuild boot --store-path $system
}
