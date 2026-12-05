#!/usr/bin/env nu

# Post the messages in the spool to the Discord webhook of their channel, the alert channel first and old to new.
#
# A message is deleted once Discord has it, or when Discord rejects it for good (logged). Any other trouble, a rate
# limit, a server error or no answer at all, ends the run with exit status 1: the message stays, and the retry is a
# restart of the unit.
#
# The directory of the spool is $env.NOTIFY_SPOOL, the webhook URLs are the credentials `alert` and `log`.
def main [] {
    for channel in [alert log] {
        let directory = $env.NOTIFY_SPOOL | path join $channel
        # Whatever could not be delivered for six hours is not news anymore; this includes leftovers of a crash.
        ls --all --full-paths $directory | where modified < ((date now) - 6hr) | each {|file| rm $file.name } | ignore

        # The URL is the secret; it is never printed.
        let url = open --raw ($env.CREDENTIALS_DIRECTORY | path join $channel) | str trim
        for file in (ls --full-paths $directory | sort-by name) {
            let text = open --raw $file.name
            # Discord limits the characters, not the bytes.
            let chars = $text | split chars --code-points
            let content = if ($chars | length) > 2000 { $"($chars | first 1999 | str join)…" } else { $text }

            # The error of nushell can quote the URL, which is the secret. Print what is known to be clean instead.
            let reply = try {
                http post --full --allow-errors --max-time 15sec --content-type application/json $url {
                    content: $content
                    # Never ping anyone, whatever the message says.
                    allowed_mentions: { parse: [] }
                }
            } catch {|err|
                print --stderr $"no answer from Discord: ($err.msg) ($err.details.code)"
                exit 1
            }

            if $reply.status >= 200 and $reply.status < 300 {
                rm $file.name
            } else if $reply.status == 429 or $reply.status >= 500 {
                print --stderr $"Discord answered HTTP ($reply.status)"
                exit 1
            } else {
                let body = $reply.body | to json --raw | str substring --grapheme-clusters 0..<300
                print --stderr $"<3>Discord rejected a ($channel) message, HTTP ($reply.status): ($body)"
                rm $file.name
            }
        }
    }
}
