#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#systemd --command nu --no-config-file

# Run the checks and name the ones that fail. Exits 1 when a check fails.
#
# The alert shows the last line this run logs. `systemctl start` only says "See systemctl status …", so this prints
# the list of failed checks as the last line.
def main [
    ...checks: string # Check units, like health-ssh.service
] {
    # NOTE; Every check runs, also after one failed: the alert lists them all.
    let failed = $checks | where {|check| (^systemctl start $check | complete).exit_code != 0 }

    if ($failed | is-not-empty) {
        print --stderr $"failed checks: ($failed | str join ', ')"
        exit 1
    }
}
