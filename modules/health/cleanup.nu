#!/usr/bin/env nu

# After a boot that turned healthy: the system profile is the running generation, the generations newer than it never
# turned healthy and are deleted, older ones beyond `keep` too, and the boot entries follow.
def main [
    keep: int # Generations to keep, the running one included
] {
    let profile = "/nix/var/nix/profiles/system"
    # The path of a bind mount is not the path of what it mounts, the device and inode are.
    let identity = {|path| ^stat --dereference --format "%d:%i" $path | str trim }

    # A live switch is not a boot: what runs is not what booted, and it is not for this to decide about.
    let booted = do $identity /run/booted-system
    if (do $identity /run/current-system) != $booted {
        print "the running system was switched since the boot, leaving the generations alone"
        return
    }

    let generations = glob $"($profile)-*-link"
        | each {|link|
            {
                number: ($link | path basename | parse "system-{number}-link" | get number.0 | into int)
                toplevel: (^readlink $link | str trim)
                id: (do $identity $link)
            }
        }
        | sort-by number
    let running = $generations | where id == $booted | last
    let current = ^readlink $profile | parse "system-{number}-link" | get number.0 | into int
    let failed = $generations | where number > $running.number | get number
    let history = $generations | where number < $running.number | reverse | skip ($keep - 1) | get number
    let doomed = $failed | append $history

    if $current == $running.number and ($doomed | is-empty) {
        print $"generation ($running.number) is the current one, nothing to clean up"
        return
    }

    # nix-env refuses to delete the current generation.
    ^nix-env --profile $profile --switch-generation $running.number
    if ($doomed | is-not-empty) {
        ^nix-env --profile $profile --delete-generations ...($doomed | each {|number| $number | into string })
    }
    run-external $env.HEALTH_INSTALL_BOOT_LOADER $running.toplevel
}
