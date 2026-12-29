#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#nix nixpkgs#nixos-rebuild-ng nixpkgs#openssh nixpkgs#git --command nu --no-config-file

# Update installed hosts. Run it inside a checkout of the repository.
def main [] {
    help main
}

## Constants
#

# The modes nixos-rebuild takes with --store-path.
const MODES = ["switch" "boot" "test" "dry-activate"]

# The private key push signs with, readable by root only. Only builder has it.
# SEEALSO; modules/secrets, which decrypts it at boot, and modules/personality/builder
const SIGNING_KEY = "/run/keys/nix-signing-key"

def shell-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

## Command wrapper
#

# Run a command body in the repository.
def in-repo [
    body: closure # Called without arguments
] {
    # NOTE; The working directory names the repository, because a packaged update.nu lives in the nix store.
    let toplevel = ^git rev-parse --show-toplevel | complete
    let repo = $toplevel.stdout | str trim
    if $toplevel.exit_code != 0 or not ($repo | path join "maintainers" "update.nu" | path exists) {
        error make --unspanned { msg: "update.nu runs inside a checkout of its repository: cd into it first" }
    }
    cd $repo
    do $body
}

## Hosts
#

def load-host [
    name: string # Host name, like beta for beta.nix
]: nothing -> record {
    # NOTE; Only the facts: evaluating the whole host is slow, and push gets a built system.
    let facts = ^nix-instantiate --eval --strict --json modules/facts/facts.nix --attr $name | from json
    if $facts.deploy == "none" {
        error make --unspanned { msg: $"($name) has `deploy = \"none\"`: not a deployable host" }
    }
    { name: $name, facts: $facts }
}

# Build the system of a host from this checkout and return its store path; the end of its output shows when it fails.
def build-system [
    h: record # From load-host
]: nothing -> string {
    # NOTE; Too noisy for the terminal, so only the end is shown on failure. `nixos-rebuild build` would leave a result
    # link in the checkout.
    let result = ^nix-build $"($h.name).nix" --attr system.config.system.build.toplevel --no-out-link | complete
    if $result.exit_code != 0 {
        print --stderr "nix-build failed; the end of its output:"
        print --stderr ($result.stderr | lines | last 25 | str join "\n")
        error make --unspanned { msg: $"building ($h.name) failed" }
    }
    $result.stdout | str trim
}

## Commands
#

# Build this machine from the checkout and activate the result.
#
# Modes:
#   switch        activate now and at every boot
#   boot          activate at the next boot
#   test          activate now, a reboot returns to the previous system
#   dry-activate  print what switch would change
#
# To undo a switch, pick the previous generation in the boot menu, or use:
#   sudo nixos-rebuild switch --rollback --no-reexec
# Without --no-reexec, nixos-rebuild first builds itself from a NixOS configuration that the hosts lack.
#
# The switch inhibitors can refuse the previous generation. The system profile then points at it already, and a second
# --rollback goes back one more. Boot into it instead, using this command and a reboot:
#   sudo /nix/var/nix/profiles/system/bin/switch-to-configuration boot
@example "Update devlin, on devlin" "update.nu update"
@example "Update devlin from its next boot, on devlin" "update.nu update --mode boot"
def "main update" [
    --mode: string = "switch" # switch, boot, test or dry-activate
] {
    if $mode not-in $MODES {
        error make { 
            msg: $"the mode is one of ($MODES | str join ', '), got '($mode)'"
            label: {
                text: $"Pick one of ($MODES | str join ', ')"
                span: (metadata $mode).span
            }
        }
    }
    in-repo {
        let h = load-host (sys host).hostname
        print $"Building ($h.name)"
        let system = build-system $h
        # NOTE; nixos-rebuild runs the pre-switch checks after it sets the system profile. Run them first, so a refused
        # system stays out of the boot menu and out of the rollback. Only switch needs this: the checks let boot pass,
        # and the other modes leave the profile alone.
        # HELP; NIXOS_NO_CHECK=1 skips the checks, here and in nixos-rebuild, because sudo keeps that variable.
        if $mode == "switch" {
            ^sudo ($system | path join "bin" "switch-to-configuration") check
        }
        print $"Activating ($system): ($mode)"
        ^nixos-rebuild $mode --store-path $system --sudo
    }
}

# Sign a system on builder, copy it to a host, and make it the next boot. Reboot the host to finish the update.
#
# Run it on builder, from an account that may run nix with sudo: only root can read the signing key.
#
# With `deploy = "substitute"` (facts) the host downloads what its binary caches have and this machine sends the rest;
# with `deploy = "push"` this machine sends everything. The host refuses unsigned paths, and boots only a system that
# another signer of the fleet signed (modules/binary-cache).
#
# Before the first push, once:
#   1. Make the signing key pair of builder with deploy.nu generate-secrets builder.
#   2. For --user builder, authorize a login key of that account in modules/deploy.nix.
#   3. Run update.nu update on builder and on every host to push to. Reboot builder, which decrypts its key at boot.
@example "Push the system builder made for beta, on builder" "update.nu push beta /nix/store/<hash>-nixos-system-beta-<version> --user builder"
def "main push" [
    host: string # Host name, like beta for beta.nix
    system: path # The system: its store path, or an out link to it like result
    --user: string # Login account on the host, which may run boot-system with sudo; default the one ssh picks
    --identity: path # Private key file to log in with; default the keys ssh picks
] {
    # Expand before the run changes to the repository root. An out link resolves to its store path.
    let system = $system | path expand
    # NOTE; Without IdentitiesOnly, ssh first tries every key of the ssh-agent, and sshd closes the login after a few
    # refused keys.
    let identity_options = if $identity == null { [] } else {
        ["-o" "IdentitiesOnly=yes" "-i" ($identity | path expand --strict)]
    }
    in-repo {
        let h = load-host $host
        let hostname_file = $system | path join "etc" "hostname"
        if not ($hostname_file | path exists) {
            error make --unspanned { msg: $"($system) is not a NixOS system in the store of this machine" }
        }
        let system_host = open --raw $hostname_file | str trim
        if $system_host != $h.name {
            error make --unspanned { msg: $"($system) is the system of '($system_host)', not of ($h.name)" }
        }

        let ssh = $h.facts.services.ssh
        let destination = if $user == null { $ssh.host } else { $"($user)@($ssh.host)" }
        let ssh_options = [
            # BatchMode turns a prompt into a failure.
            "-o" "ConnectTimeout=10" "-o" "BatchMode=yes"
            # NOTE; Only the host keys in /etc/ssh/ssh_known_hosts count, pinned on every host.
            "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=yes"
            "-o" $"Port=($ssh.port)"
            ...$identity_options
        ]

        print $"Signing ($system)"
        # NOTE; The whole closure, because the host checks the signature of every path it receives.
        let sign = (^sudo nix --extra-experimental-features nix-command store sign --recursive --key-file $SIGNING_KEY $system
            | complete)
        if $sign.exit_code != 0 {
            error make --unspanned {
                msg: $"signing ($system) failed, nothing was copied: ($sign.stderr | str trim)"
                help: $"signing needs sudo and ($SIGNING_KEY), which only builder has"
            }
        }

        print $"Copying ($system) to ($destination)"
        # SEEALSO; modules/facts/schema.nix
        let substitute = if $h.facts.deploy == "substitute" { ["--substitute-on-destination"] } else { [] }
        # NOTE; Quoted, because nix splits NIX_SSHOPTS like a shell command, without expanding anything.
        # NOTE; Too noisy for the terminal, so only the end is shown on failure.
        let copy = with-env { NIX_SSHOPTS: ($ssh_options | each {|word| $word | shell-quote } | str join " ") } {
            ^nix --extra-experimental-features nix-command copy ...$substitute --to $"ssh-ng://($destination)" $system | complete
        }
        if $copy.exit_code != 0 {
            print --stderr "nix copy failed; the end of its output:"
            print --stderr ($copy.stderr | lines | last 25 | str join "\n")
            error make --unspanned { msg: $"copying ($system) to ($destination) failed" }
        }

        # NOTE; The sudo rule of the builder account allows this full path without arguments only (modules/deploy.nix).
        # SEEALSO; modules/binary-cache/boot-system.nu
        { system: $system } | to json --raw | ^ssh ...$ssh_options $destination sudo --non-interactive /run/current-system/sw/bin/boot-system
        print $"($h.name) boots ($system) next: reboot it to finish the update"
    }
}
