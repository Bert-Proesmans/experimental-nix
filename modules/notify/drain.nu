#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#systemd --command nu --no-config-file

# The journal entries that systemd (PID 1) writes when a service stops: SD_MESSAGE_UNIT_SUCCESS and
# SD_MESSAGE_UNIT_FAILURE_RESULT in sd-messages.h.
# Like OnSuccess= and OnFailure=, this only fires when the unit goes inactive or failed. A service that keeps running,
# or stays "active (exited)" through RemainAfterExit=, reports nothing.
const outcomes = {
    "7ad2d189f7e94e70a38c781354912448": "success"
    "d9b373ed55a64feb8242e02dbe79a49c": "failure"
}

# Post to Discord when a watched service finishes.
def main [
    reported: path # JSON file: { success: { <unit>: <channel> }, failure: { <unit>: <channel> } }
    log_credential: string # The credential with the webhook URL of the log channel
    alert_credential: string # The credential with the webhook URL of the alert channel
    --max-age: duration = 6hr # Without a cursor, outcomes older than this are not delivered
] {
    let reported = open $reported
    let cursor = $env.STATE_DIRECTORY | path join "cursor"
    let position = if ($cursor | path exists) {
        [$"--after-cursor=(open --raw $cursor | str trim)"]
    } else {
        [$"--since=@((date now) - $max_age | format date '%s')"]
    }
    let urls = {
        alert: (open --raw ($env.CREDENTIALS_DIRECTORY | path join $alert_credential) | str trim)
        log: (open --raw ($env.CREDENTIALS_DIRECTORY | path join $log_credential) | str trim)
    }

    # One group of matches per outcome, with "+" between groups.
    #
    # NOTE; _PID=1 is set by journald, not by the writer, so only what PID 1 logged passes.
    #
    # WARN; journalctl refuses a leading "+", so `skip 1` drops the first one.
    let matches = $outcomes | transpose "id" "outcome" | each {|it|
        let units = $reported | get $it.outcome | columns
        # WARN; A group without UNIT= would pass every unit, so an outcome nobody watches gets no group.
        if ($units | is-not-empty) { ["+" "_PID=1" $"MESSAGE_ID=($it.id)" ...($units | each { $"UNIT=($in)" })] }
    } | flatten | skip 1

    # NOTE; --boot=all: without it journalctl reads /proc/sys/kernel/random/boot_id, which ProcSubset=pid hides.
    ^journalctl --follow --boot=all --no-tail --output json --output-fields MESSAGE_ID,UNIT,UNIT_RESULT,INVOCATION_ID ...$position ...$matches
    | lines
    | each {|line|
        let entry = $line | from json
        let outcome = $outcomes | get $entry.MESSAGE_ID
        let channel = $reported | get $outcome | get $entry.UNIT
        let text = message $outcome $entry
        if $text != null { deliver ($urls | get $channel) $channel $text }
        # NOTE; Written aside, then renamed: a half-written cursor would break every restart.
        $entry.__CURSOR | save --force $"($cursor).new"
        mv --force $"($cursor).new" $cursor
    }
    | ignore
}

# Builds "<unit>: <result>", plus the last line the run logged.
# A failure is always announced. A success only when the run logged a line at notice (`<5>`) or louder, see the `notify`
# option.
#
# WARN; Assumes journald stored the last lines of the run before the outcome that PID 1 logs. journald reads the output
# of a service and the messages of PID 1 from different sockets, so the order is not guaranteed; a line that comes in
# late is left out (and a success without it is not announced).
def message [outcome: string, entry: record] {
    let level = if $outcome == "success" { ["--priority" "notice"] } else { [] }
    let last = ^journalctl --quiet --output json --output-fields MESSAGE --lines 1 ...$level $"_SYSTEMD_INVOCATION_ID=($entry.INVOCATION_ID)" | from json
    if $outcome == "success" and $last == null {
        return
    }

    let summary = $"($entry.UNIT): (if $outcome == "success" { "success" } else { $entry.UNIT_RESULT })"
    # A line that is not printable text is left out.
    let line = if ($last.MESSAGE? | describe) == "string" { $last.MESSAGE | str trim } else { "" }
    if ($line | is-empty) { $summary } else { $"($summary): ($line)" }
}

def deliver [url: string, channel: string, text: string] {
    let chars = $text | split chars --code-points
    let content = if ($chars | length) > 2000 { $"($chars | first 1999 | str join)…" } else { $text }

    # WARN; Never print the raw error: it can quote the webhook URL.
    let reply = try {
        http post --full --allow-errors --max-time 15sec --content-type "application/json" $url {
            content: $content
            allowed_mentions: { parse: [] }
        }
    } catch {|err|
        { failure: $"no answer from Discord: ($err.msg) ($err.details.code)" }
    }

    # NOTE; `error make` instead of `exit`: `exit` inside the `each` of main prints a nushell internal error.
    #
    # WARN; Made outside `catch`: an error made inside would carry the original as its cause, which can quote the webhook URL.
    if ($reply.failure? != null) {
        error make { msg: $reply.failure }
    }
    if $reply.status >= 200 and $reply.status < 300 {
        return
    }
    if $reply.status == 429 or $reply.status >= 500 {
        error make { msg: $"Discord answered HTTP ($reply.status)" }
    }
    # NOTE; Any other 4xx fails again on every retry: log it and move on, so it doesn't block the messages after it.
    let body = $reply.body | to json --raw | str substring --grapheme-clusters 0..<300
    print --stderr $"<3>Discord rejected a ($channel) message, HTTP ($reply.status): ($body)"
}
