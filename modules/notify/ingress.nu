#!/usr/bin/env nu

# Store the message of one connection to the notification socket in the spool.
#
# The connection is stdin: the first line is the channel (log or alert), the rest is the message text. Replies `ok` on
# stdout when the message is stored. Anything else is rejected with an error and exit status 1, and stores nothing.
#
# The directory of the spool is $env.NOTIFY_SPOOL.
def main [] {
    # One byte more than the limit tells a message that is too long from one that just fits.
    let input = ^head -c 16385 | into binary
    if ($input | bytes length) > 16384 {
        error make { msg: "rejected: the message is longer than 16384 bytes" }
    }

    let request = $input | decode utf-8 | split row --number 2 "\n"
    let channel = $request.0
    if ($request | length) < 2 or $channel not-in [log alert] {
        error make { msg: "rejected: the first line must be the channel, log or alert, followed by the message" }
    }
    let message = $request.1
    if ($message | str trim | is-empty) {
        error make { msg: "rejected: the message is blank" }
    }

    # The drain ignores hidden files, so the message is complete or absent. Names sort from old to new.
    let name = $"(date now | into int)-(random uuid)"
    let directory = $env.NOTIFY_SPOOL | path join $channel
    $message | save $"($directory)/.($name)"
    mv $"($directory)/.($name)" ($directory | path join $name)
    print ok
}
