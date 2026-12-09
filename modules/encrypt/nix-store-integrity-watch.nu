#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#systemd --command nu --no-config-file

# Start the verify of the Nix store on each dm-integrity checksum failure in the kernel log. Runs until stopped.
#
# Environment:
#   VERIFY_UNIT  the unit that verifies the Nix store
#
# NOTE; --dmesg covers the whole current boot, so failures from the initrd also trigger one start.

def main []: nothing -> nothing {
    ^journalctl --dmesg --follow --output=cat --grep "integrity: .*Checksum failed"
        | lines
        | each {|_|
            # NOTE; A start refused by the start limit of the unit does not end the watch.
            try { ^systemctl start --no-block $env.VERIFY_UNIT }
        }
        | ignore
}
