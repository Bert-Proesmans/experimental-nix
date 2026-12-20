#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#clevis nixpkgs#cryptsetup nixpkgs#coreutils --command nu --no-config-file

# Bind the LUKS devices to the tang servers: add a clevis keyslot per device, prove it opens the device,
# and only then drop the clevis keyslots that were there.
#
# Assumes the recovery passphrase comes on stdin. It authorizes the changes; its keyslot is never touched.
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

@example "Bind the volumes of this host to the tang server of beta" "open --raw recovery.key | sudo deploy-rebind-volumes ({ t: 1, pins: { tang: [{ url: 'http://beta.local:7654', thp: '<thumbprint>' }] } } | to json --raw | encode base64)"
def main [
    encoded_sss: string # The clevis sss config, JSON in base64: deploy.nu sends only shell-inert words over ssh
] {
    # NOTE; Bytes, untouched: a trailing newline belongs to the passphrase.
    let key = ^cat | into binary
    if ($key | bytes length) == 0 {
        error make { msg: "deploy-rebind-volumes: empty key on stdin" }
    }
    let sss = $encoded_sss | decode base64 | decode utf-8
    for device in ($env.LUKS_DEVICES | from json) {
        let old = clevis-slots $device
        $key | ^clevis luks bind -d $device -k - sss $sss
        let new = clevis-slots $device | where {|slot| $slot not-in $old }
        if ($new | is-empty) {
            error make { msg: $"deploy-rebind-volumes: no new clevis keyslot on ($device)" }
        }
        let slot = $new | first
        # The new keyslot has to open the device with the key from the tang servers alone, without anyone typing.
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
