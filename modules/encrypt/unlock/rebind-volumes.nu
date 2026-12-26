#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#clevis nixpkgs#cryptsetup --command nu --no-config-file

# Bind the LUKS devices to the tang servers: add a clevis keyslot per device, prove it opens the device,
# and only then drop the clevis keyslots that were there.
#
# Reads JSON from stdin: { sss: <the clevis sss config>, key: <the recovery passphrase, in base64> }
# clevis needs the passphrase to add a key to a device. The passphrase itself keeps working.
#
# clevis contacts the tang servers twice per device, over HTTP at the url of each:
#   clevis luks bind  GET <url>/adv/<thp>: fetches the public keys of the server, to encrypt the new key with
#   clevis luks pass  POST <url>/rec/<key id>: has the server help decrypt the new key, like at boot
#
# Environment:
#   LUKS_DEVICES  JSON: the LUKS devices to bind
#
# NOTE; clevis has no long flags: -d device, -s keyslot, -k - reads the existing passphrase from stdin, -f skips the
# confirmation (unbind).

# The clevis keyslots of device. Listing fails when the device has no clevis keyslot: none.
def clevis-slots [device: string]: nothing -> list<string> {
    let listing = ^clevis luks list -d $device | complete
    if $listing.exit_code != 0 {
        return []
    }
    $listing.stdout | lines | parse --regex '^(?<slot>\d+):' | get slot
}

# The tang server in input, as clevis takes it.
def parse-server [input: record<url: string, thp: string>]: nothing -> record<url: string, thp: string> {
    let url = $input.url | url parse
    if $url.scheme not-in ["http" "https"] {
        error make { msg: $"deploy-rebind-volumes: a tang server speaks http or https, not ($url.scheme)" }
    }
    # NOTE; clevis appends /adv and /rec to the url.
    { url: ($url | url join | str trim --right --char "/"), thp: $input.thp }
}

@example "Bind the volumes of this host to the tang server of beta" "{ sss: { t: 1, pins: { tang: [{ url: 'http://beta.local:7654', thp: '<thumbprint>' }] } }, key: (open --raw recovery.key | encode base64) } | to json --raw | sudo deploy-rebind-volumes"
def main [] {
    # WARN; Drop the parse error, it prints the key. The null then fails the type of input.
    let parsed = try { open --raw /dev/stdin | from json --strict } catch { null }
    let input: record<sss: record<t: int, pins: record<tang: table<url: string, thp: string>>>, key: string> = $parsed
    let key = $input.key | decode base64
    let servers = $input.sss.pins.tang | each {|server| parse-server $server }
    let sss = { t: $input.sss.t, pins: { tang: $servers } } | to json --raw
    let devices = $env.LUKS_DEVICES | from json
    # NOTE; Before the first change, and before clevis contacts a url of the input.
    for device in $devices {
        if ($key | ^cryptsetup open --test-passphrase --key-file - $device | complete).exit_code != 0 {
            error make { msg: $"deploy-rebind-volumes: the key does not open ($device)" }
        }
    }
    for device in $devices {
        let old = clevis-slots $device
        # Contacts every tang server (adv).
        $key | ^clevis luks bind -d $device -k - sss $sss
        let new = clevis-slots $device | where {|slot| $slot not-in $old }
        if ($new | is-empty) {
            error make { msg: $"deploy-rebind-volumes: no new clevis keyslot on ($device)" }
        }
        let slot = $new | first
        # The new keyslot has to open the device with the key from the tang servers alone, without anyone typing.
        # Contacts the tang servers (rec).
        let opens = try {
            ^clevis luks pass -d $device -s $slot | ^cryptsetup open --test-passphrase --key-file - $device
            true
        } catch {
            false
        }
        if not $opens {
            $key | ^clevis luks unbind -d $device -s $slot -f
            error make { msg: $"deploy-rebind-volumes: the new keyslot ($slot) does not open ($device), removed it" }
        }
        for old_slot in $old {
            $key | ^clevis luks unbind -d $device -s $old_slot -f
        }
    }
}
