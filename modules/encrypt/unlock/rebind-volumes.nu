#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#clevis nixpkgs#coreutils nixpkgs#cryptsetup nixpkgs#curl nixpkgs#gawk --command nu --no-config-file

# The keyslots that clevis made on device. A keyslot is one of the keys that can unlock the encrypted volume.
def clevis-slots [device: string]: nothing -> list<string> {
    # NOTE; Read from the LUKS2 metadata, where clevis stores a token for each of its keyslots. `clevis luks list`
    # prints text for people, and skips a keyslot it cannot read.
    ^cryptsetup luksDump --dump-json-metadata $device
        | from json
        | get tokens
        | values
        | where {|token| $token.type == "clevis" }
        | get keyslots
        | flatten
}

# The tang server in input, as clevis takes it.
#
# WARN; Return only url with thp or adv, and adv only as a record, because clevis reads the files that cacert, cert, key
# and a text in adv name, and it runs as root.
def parse-server [input: record<url: string>]: nothing -> record {
    let trust = $input | reject url
    let kind = $trust | columns
    if not (($kind == ["thp"] and ($trust.thp | describe) == "string") or ($kind == ["adv"] and ($trust.adv | describe --detailed).type == "record")) {
        error make { msg: "a tang server has a url and either thp, a text, or adv, a record" }
    }
    let url = $input.url | url parse
    if $url.scheme not-in ["http" "https"] {
        error make { msg: $"a tang server speaks http or https, not ($url.scheme)" }
    }
    # NOTE; clevis appends /adv and /rec to the url.
    { url: ($url | url join | str trim --right --char "/") } | merge $trust
}

# Whether a clevis keyslot opens the device with the key from the tang servers alone, without anyone typing.
# Contacts the tang servers (rec).
def opens [device: string, slot: string]: nothing -> bool {
    try {
        ^clevis luks pass -d $device -s $slot | ^cryptsetup open --test-passphrase --key-file - $device
        true
    } catch {
        false
    }
}

# Bind the keys volume to the tang servers: add a clevis keyslot, prove it opens the volume, and only then drop the
# clevis keyslots that were there.
#
# Reads JSON from stdin: { sss: <the clevis sss config>, key: <the recovery passphrase, in base64> }
# clevis needs the passphrase to add a key to the volume. The passphrase itself keeps working.
#
# clevis contacts the tang servers twice, over HTTP at the url of each:
#   clevis luks bind  GET <url>/adv/<thp>: fetches the public keys of the server, to encrypt the new key with. Skipped
#                     for a server that comes with adv, its advertisement, which holds those keys
#   clevis luks pass  POST <url>/rec/<key id>: has the server help decrypt the new key, like at boot
# thp is the thumbprint of a server: the hash of its public signing key, by which clevis recognizes the real server.
# A server with adv is an unlock gate, which answers after somebody approves on Discord. This waits 10 minutes for that.
#
# Environment:
#   LUKS_DEVICE  the LUKS device of the keys volume
#
# NOTE; clevis has no long flags: -d device, -s keyslot, -k - reads the existing passphrase from stdin, -f skips the
# confirmation (unbind).
@example "Bind the keys volume of this host to the tang server of toot" "{ sss: { t: 1, pins: { tang: [{ url: 'http://toot.default.omega.oraclevcn.com:7654', thp: '<thumbprint>' }] } }, key: (open --raw recovery.key | encode base64) } | to json --raw | sudo deploy-rebind-volumes"
def main [] {
    # WARN; Keep cat, which reads the open stdin. `open /dev/stdin` opens the file behind it again, as root, so builder
    # could hand over a file it may not read.
    # WARN; Drop the parse error, it prints the key. The null then fails the type of input.
    let parsed = try { ^cat | from json --strict } catch { null }
    let input: record<sss: record<t: int, pins: record<tang: table<url: string>>>, key: string> = $parsed
    let key = $input.key | decode base64
    let servers = $input.sss.pins.tang | each {|server| parse-server $server }
    let sss = { t: $input.sss.t, pins: { tang: $servers } } | to json --raw
    let device = $env.LUKS_DEVICE
    # NOTE; Before the first change, and before clevis contacts a url of the input.
    if ($key | ^cryptsetup open --test-passphrase --key-file - $device | complete).exit_code != 0 {
        error make { msg: $"the key does not open ($device)" }
    }
    let old_slots = clevis-slots $device
    # Contacts every tang server (adv).
    $key | ^clevis luks bind -d $device -k - sss $sss
    let new_slots = clevis-slots $device | where {|slot| $slot not-in $old_slots }
    if ($new_slots | is-empty) {
        error make { msg: $"no new clevis keyslot on ($device)" }
    }
    let slot = $new_slots | first
    let gated = $servers | any {|server| "adv" in $server }
    if $gated {
        print "Approve on Discord within 10 minutes. Until then clevis reports that it cannot communicate with the server"
    }
    let deadline = (date now) + 10min
    mut opened = opens $device $slot
    while not $opened and $gated and (date now) < $deadline {
        sleep 5sec
        $opened = opens $device $slot
    }
    if not $opened {
        $key | ^clevis luks unbind -d $device -s $slot -f
        error make { msg: $"the new keyslot ($slot) does not open ($device), removed it" }
    }
    for old_slot in $old_slots {
        $key | ^clevis luks unbind -d $device -s $old_slot -f
    }
}
