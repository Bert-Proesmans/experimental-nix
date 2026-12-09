#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#systemd --command nu --no-config-file

# Run the checks and name the ones that fail. Exits 1 when the failed checks differ from those of the last run, so a
# failure is alerted once, not every interval. Logs a notice when all checks pass again.
#
# The alert shows the last line this run logs. `systemctl start` only says "See systemctl status …", so this prints
# the list of failed checks as the last line.
def main [
    ...checks: string # Check units, like health-ssh.service
] {
    # NOTE; Every check runs, also after one failed: the alert lists them all.
    let failed = $checks | where {|check| (^systemctl start $check | complete).exit_code != 0 }

    # Fact expectation: the failed checks of the last run; a missing file (the first run since boot) reads as none.
    let told = $env.RUNTIME_DIRECTORY | path join "failed.json"
    let before = if ($told | path exists) { open $told } else { [] }
    $failed | save --force $told

    if $failed == $before {
        if ($failed | is-not-empty) { print $"failed checks, already alerted: ($failed | str join ', ')" }
        return
    }
    if ($failed | is-empty) {
        print "<5>all checks pass again"
        return
    }
    print --stderr $"failed checks: ($failed | str join ', ')"
    exit 1
}
