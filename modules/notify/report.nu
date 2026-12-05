#!/usr/bin/env nu

# Report the outcome of the unit that started this one (with OnSuccess= or OnFailure=) to a channel: the unit, its
# result and the last line of its output. Systemd tells the details in $env.MONITOR_*.
def main [
    channel: string # log or alert
] {
    # A unit that succeeds with another exit status than 0 (SuccessExitStatus=) had nothing to report.
    if $env.MONITOR_SERVICE_RESULT == success and $env.MONITOR_EXIT_STATUS != "0" {
        return
    }

    let output = ^journalctl --no-pager --output cat --lines 1 $"_SYSTEMD_INVOCATION_ID=($env.MONITOR_INVOCATION_ID)"
    ^notify $channel $"($env.MONITOR_UNIT): ($env.MONITOR_SERVICE_RESULT)\n($output | str trim)"
}
