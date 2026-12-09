#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#nix --command nu --no-config-file

# Delete old system generations and garbage collect the store. Run after a healthy boot.
def main [
    age: string # System generations older than this are deleted, like `30d`: `nix-env --delete-generations` syntax
] {
    let profile = "/nix/var/nix/profiles/system"
    let booted = "/run/booted-system" | path expand

    if ($profile | path expand) != $booted {
        # NOTE; After a fallback boot the profile still points at the newer generation that failed. Deleting by age keeps the
        # profile's generation, not the booted one, so make the booted one current first.
        let running = glob $"($profile)-*-link"
            | where {|link| ($link | path expand) == $booted }
            | each { path basename | parse "system-{number}-link" | get number.0 | into int }
            | math max
        ^nix-env --profile $profile --switch-generation $running
    }
    ^nix-env --profile $profile --delete-generations $age
    # NOTE; Deleting generations leaves their boot entries behind, and those entries can't boot. Reinstalling the boot loader
    # removes them.
    run-external $env.HEALTH_INSTALL_BOOT_LOADER $booted

    ^nix-collect-garbage
}
