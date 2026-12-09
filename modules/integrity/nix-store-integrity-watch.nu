#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#systemd --command nu --no-config-file

# Start the verify of the Nix store on each dm-integrity checksum failure of its device in the kernel log. Runs until
# stopped.
#
# Environment:
#   VERIFY_UNIT           the unit that verifies the Nix store
#   STORE_DEVICE          the dm-integrity device of the Nix store, /dev/mapper/<name>
#   STORE_BACKING_DEVICE  the device that holds it
#
# NOTE; --dmesg covers the whole current boot, so failures from the initrd also trigger one start.
# NOTE; The kernel names the device by its kernel name: the dm-integrity device (dm-N) on a standalone device, the
# device that holds it on an inline one. The AEAD volumes report through dm-crypt as "INTEGRITY AEAD ERROR", which
# does not match.

def main []: nothing -> nothing {
    let names = [$env.STORE_DEVICE $env.STORE_BACKING_DEVICE]
        | each {|device| $device | path expand | path basename }
        | str join "|"
    ^journalctl --dmesg --follow --output=cat --grep $"integrity: \(($names)\): Checksum failed"
        | lines
        | each {|_|
            # NOTE; A start refused by the start limit of the unit does not end the watch.
            try { ^systemctl start --no-block $env.VERIFY_UNIT }
        }
        | ignore
}
