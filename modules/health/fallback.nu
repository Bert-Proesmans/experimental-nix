#!/usr/bin/env nu

# Fails unless a reboot leads to another boot entry that still has tries left. An entry that is out of tries is skipped by
# systemd-boot, except when every entry is: then the reboot ends up in this boot again, forever.
def main [] {
    # systemd-boot sets the variable to the entry of this boot, as four bytes of attributes and its path as UTF-16.
    let booted = open --raw $env.HEALTH_BOOT_COUNT_PATH
        | bytes at 4..
        | decode utf-16le
        | str trim --char (char nul)
        | split row '\'
        | last
    let others = glob $"($env.HEALTH_BOOT_ENTRIES)/nixos-*.conf"
        | path basename
        | where {|entry| $entry != $booted and $entry !~ '\+0(-\d+)?\.conf$' }

    if ($others | is-empty) {
        error make { msg: $"no boot entry other than ($booted) has tries left, staying up" }
    }
}
