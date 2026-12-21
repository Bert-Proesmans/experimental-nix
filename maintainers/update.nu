#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#nix nixpkgs#nixos-rebuild-ng nixpkgs#openssh nixpkgs#git --command nu --no-config-file

# NOTE; update.nu writes no file of the repository. nixos-rebuild sets the system profile and activates the system.
# Every generation stays in the system profile, so the boot menu is the undo, and so is a rollback on the host using;
# sudo nixos-rebuild switch --rollback --no-reexec
#
# NOTE; Without --no-reexec, nixos-rebuild first builds itself from a NixOS configuration on the host, and the hosts
# keep none.
# WARN; A second --rollback goes back one more generation. When the switch inhibitors refuse the older generation, the
# system profile already points at it: make it the next boot, and reboot, using;
# sudo /nix/var/nix/profiles/system/bin/switch-to-configuration boot
#
# NOTE; Only the machine running update.nu builds its own system. Every other host gets a system that a signer of the
# fleet built: its nix daemon accepts a store path from the binary cache, or from the login account (which it does not
# trust), only with a signature by a key of its trusted-public-keys, and boot-system boots only what a signer other than
# that host signed.
# SEEALSO; modules/binary-cache, the place for the binary cache and the public keys of the signers, and boot-system

# Update the system of an installed host. Run it inside a checkout of the repository.
#
# update runs `nixos-rebuild <mode>` on the machine running update.nu, from this checkout. push and fetch put a signed
# system on another host and make it the system of its next boot, with boot-system of that host: push copies it from
# this machine, fetch has the host download it from its binary caches.
#
# The other host is reached on the host and port of its ssh service fact. The login account (yours, or --user) accepts
# your keys and runs boot-system with sudo without a password, like the builder account. The host must answer with a
# host key that the system known hosts of this machine list under the host and port of that fact.
def main [] {
    help main
}

## Constants
#

# NOTE; Validation patterns with one named capture: parsers return the capture, never their raw input, so only
# validated text flows on.
const HOST_NAME = '^(?<name>[a-z][a-z0-9-]*)$'
# NOTE; A login and a host become ssh arguments: no leading - that ssh reads as an option.
const USER_NAME = '^(?<name>[a-z_][a-z0-9_-]*)$'
const SSH_HOST = '^(?<host>[A-Za-z0-9_][A-Za-z0-9._:-]*)$'
const SYSTEM_PATH = '^(?<path>/nix/store/[0-9a-z]{32}-nixos-system-[A-Za-z0-9+._-]+)$'
# The modes nixos-rebuild takes with --store-path.
const MODES = ["switch" "boot" "test" "dry-activate"]

## Command wrapper
#

# Run a command body in the repository.
def in-repo [
    body: closure
] {
    # NOTE; The working directory names the repository, because a packaged update.nu lives in the nix store.
    let toplevel = ^git rev-parse --show-toplevel | complete
    let repo = $toplevel.stdout | str trim
    if $toplevel.exit_code != 0 or not ($repo | path join maintainers update.nu | path exists) {
        error make { msg: "update.nu runs inside a checkout of its repository: cd into it first" }
    }
    cd $repo
    do $body
}

## Parsing
#

# Extract the validated value from text, or fail with error.
def parse-exactly [
    text: string
    pattern: string # Regex with one named capture
    error: string # The failure message
]: nothing -> string {
    let matches = $text | parse --regex $pattern
    if ($matches | length) != 1 {
        error make { msg: $error }
    }
    $matches | first | values | first
}

# Check a mode of switch-to-configuration.
def parse-mode [input: string]: nothing -> string {
    if $input not-in $MODES {
        error make { msg: $"the mode is one of ($MODES | str join ', '), got '($input)'" }
    }
    $input
}

# Check that text is a store path, and return it.
def parse-system-path [input: string]: nothing -> string {
    parse-exactly $input $SYSTEM_PATH $"the system is a store path like /nix/store/<hash>-nixos-system-<host>-<version>, got '($input)'"
}

# Load the facts of a deployable host.
def load-host [
    input: string # Host name, like beta for beta.nix
]: nothing -> record {
    let name = parse-exactly $input $HOST_NAME $"host must be a plain name like beta, got '($input)'"
    let entrypoint = $"($name).nix"
    if not ($entrypoint | path exists) {
        error make { msg: $"($entrypoint) is not a host entrypoint of this repository" }
    }
    # NOTE; Evaluates only the facts, because push and fetch are handed a built system.
    let facts = ^nix-instantiate --eval --strict --json modules/facts/facts.nix --attr $name | from json
    if $facts.deploy == "none" {
        error make { msg: $"($name) has `deploy = \"none\"`: not a deployable host" }
    }
    { name: $name, entrypoint: $entrypoint, facts: $facts }
}

# The name of the machine running update.nu.
def running-host []: nothing -> string {
    open --raw /proc/sys/kernel/hostname | str trim
}

## Target
#
# A session describes how to reach the target, a host other than the machine running update.nu:
#   destination  the [user@]host to log in to
#   ssh_options  the ssh options to reach it, also for nix (NIX_SSHOPTS)

# Quote a word for the shell of the target.
def shell-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

# Run a program on the target, as the login account, with the pipeline input as its stdin.
def on-target [
    session: record
    ...argv: string # The program and its arguments
] {
    # NOTE; ssh cannot pass an argument list: it joins the words into one string, which the login shell of the target
    # splits again (`$SHELL -c <string>`). Quoted, every word comes out as it went in.
    # REF; RFC 4254 section 6.5 (the "exec" request), sshd(8) LOGIN PROCESS
    # NOTE; $in is an empty stdin when there is no pipeline input. Otherwise ssh drains the stdin of update.nu, and a
    # shell loop that reads the hosts from a file stops after the first one.
    $in | run-external "ssh" ...$session.ssh_options $session.destination ...($argv | each {|word| $word | shell-quote })
}

# Open a session on the ssh service of a host other than the machine running update.nu.
def remote-session [
    h: record
    user: any # Login account, or null for the account running update.nu
    identity?: path # Private key file to log in with; default your ssh-agent and default keys
]: nothing -> record {
    if (running-host) == $h.name {
        error make { msg: $"($h.name) is the machine running update.nu: update it with update.nu update" }
    }
    let ssh_service = $h.facts.services.ssh?
    if $ssh_service == null {
        error make { msg: $"($h.name) has no ssh service fact \(services.ssh in its facts.nix): update.nu cannot reach it" }
    }
    let host = parse-exactly $ssh_service.host $SSH_HOST $"the ssh service host of ($h.name) is a DNS name, an mDNS name or an address: got '($ssh_service.host)'"
    let login = if $user == null { $host } else {
        $"(parse-exactly $user $USER_NAME $"a user is a plain account name, got '($user)'")@($host)"
    }
    # ASSUMPTION; The system of this machine records the sshd host keys of the host in its known hosts
    # (programs.ssh.knownHosts, written to /etc/ssh/ssh_known_hosts), under the host of its ssh service fact, or as
    # [host]:port when the port is not 22.
    # SEEALSO; modules/ssh.nix
    let known_name = if $ssh_service.port == 22 { $host } else { $"[($host)]:($ssh_service.port)" }
    # NOTE; BatchMode turns a prompt into a failure. Only those known hosts count: StrictHostKeyChecking refuses an
    # unknown key, UserKnownHostsFile leaves out the known hosts of the user, and HostKeyAlias looks the key up under
    # that name, also when the ssh config of the user sends the host elsewhere. ssh adds no port to an alias.
    # NOTE; With an identity, no keys of the ssh-agent: an unattended run (builder) has none. An IdentityFile in the ssh
    # config of the user is still offered.
    let identity_options = if $identity == null { [] } else {
        if not ($identity | path exists) {
            error make { msg: $"the identity ($identity) does not exist" }
        }
        ["-o" "IdentitiesOnly=yes" "-i" $identity]
    }
    let session = {
        destination: $login
        ssh_options: [
            "-o" "ConnectTimeout=10" "-o" "BatchMode=yes"
            "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=yes"
            "-o" $"HostKeyAlias=($known_name)" "-o" $"Port=($ssh_service.port)"
            ...$identity_options
        ]
    }
    # NOTE; Probes the login first, because a failed login then gets a message of its own.
    let probe = on-target $session "true" | complete
    if $probe.exit_code != 0 {
        error make { msg: $"ssh to ($login) failed: ($probe.stderr | str trim)" }
    }
    $session
}

## Steps
#

# Fail unless the system, in the store of this machine, is a NixOS system of the host.
def check-system [h: record, system: string] {
    let hostname_file = $system | path join etc hostname
    if not ($hostname_file | path exists) {
        error make { msg: $"($system) is not a NixOS system of ($h.name): it has no etc/hostname" }
    }
    let system_host = open --raw $hostname_file | str trim
    if $system_host != $h.name {
        error make { msg: $"($system) is the system of '($system_host)', not of ($h.name)" }
    }
}

# Build the system of a host from this checkout and return its store path; the end of its output shows when it fails.
def build-system [h: record]: nothing -> string {
    # NOTE; nix-build reports every derivation it builds and every path it fetches: on the terminal they bury the steps
    # of update.nu. `nixos-rebuild build` would leave a result link in the checkout.
    let result = ^nix-build $h.entrypoint --attr system.config.system.build.toplevel --no-out-link | complete
    if $result.exit_code != 0 {
        print --stderr "nix-build failed; the end of its output:"
        print --stderr ($result.stderr | lines | last 25 | str join "\n")
        error make { msg: $"building ($h.name) failed" }
    }
    parse-system-path ($result.stdout | str trim)
}

# Run the pre-switch checks of a system on this machine, as root, for the mode that follows.
def check-switch [system: string, mode: string] {
    # NOTE; The pre-switch checks of the system (system.preSwitchChecks, like the switch inhibitors of nixpkgs)
    # run before nixos-rebuild changes the system profile: a refused system stays out of the boot menu and out of the
    # rollback. nixos-rebuild sets the profile first and checks after.
    # NOTE; NIXOS_NO_CHECK=1 skips them, as in switch-to-configuration, because the checks name it when they refuse.
    # SEEALSO; modules/deploy.nix, which links pre-switch-checks into the system
    if $env.NIXOS_NO_CHECK? == "1" {
        return
    }
    ^sudo ($system | path join pre-switch-checks) $system $mode
}

# Make a system, in the store of the target, the system of its next boot.
def boot-next [session: record, system: string] {
    # NOTE; The full path and no arguments: the sudo rule of the builder account allows only that (modules/deploy.nix).
    # SEEALSO; modules/binary-cache/boot-system.nu, which checks the signature, the host and the pre-switch checks
    { system: $system } | to json --raw | on-target $session "sudo" "--non-interactive" "/run/current-system/sw/bin/boot-system"
}

## Commands
#

# Build the machine running update.nu from this checkout and activate it.
#
# Modes, see switch-to-configuration:
#   switch        activate now and at every boot
#   boot          activate at the next boot
#   test          activate now, a reboot returns to the previous system
#   dry-activate  print what switch would change
@example "Update devlin, on devlin" "update.nu update"
@example "Update devlin from its next boot, on devlin" "update.nu update --mode boot"
def "main update" [
    --mode: string = "switch" # switch, boot, test or dry-activate
] {
    let mode = parse-mode $mode
    in-repo {
        let h = load-host (running-host)
        print $"Building ($h.name)"
        let system = build-system $h
        check-switch $system $mode
        print $"Activating ($system): ($mode)"
        ^nixos-rebuild $mode --store-path $system --sudo
    }
}

# Copy a signed system from this machine to a host, and boot it next.
#
# With `deploy = "substitute"` (facts) the host downloads what its binary caches have and this machine sends the rest;
# with `deploy = "push"` this machine sends everything. The nix daemon of the host does not trust the login account: it
# refuses a path without a signature by one of its trusted-public-keys (modules/binary-cache).
@example "Push the system builder made for beta, on builder" "update.nu push beta /nix/store/<hash>-nixos-system-beta-<version> --user builder"
def "main push" [
    host: string # Host name, like beta for beta.nix
    system: path # The system: its store path, or an out link to it like result
    --user: string # Login account on the host; default the account running update.nu
    --identity: path # Private key file to log in with; default your ssh-agent and default keys
] {
    # Expand before the run changes to the repository root; resolves an out link to its store path.
    let identity = if $identity == null { null } else { $identity | path expand }
    let system_path = $system | path expand
    in-repo {
        let h = load-host $host
        let system = parse-system-path $system_path
        if not ($system | path exists) {
            error make { msg: $"($system) is not in the store of this machine: push copies from it, fetch downloads from a binary cache" }
        }
        let session = remote-session $h $user $identity
        check-system $h $system
        print $"Copying ($system) to ($session.destination)"
        # SEEALSO; modules/facts/schema.nix, option deploy
        let substitute = if $h.facts.deploy == "substitute" { ["--substitute-on-destination"] } else { [] }
        # NOTE; nix parses the NIX_SSHOPTS string like a shell command: quotes keep a word whole, nothing is expanded.
        # NOTE; nix copy lists every path it copies: on the terminal they bury the steps of update.nu.
        let copy = with-env { NIX_SSHOPTS: ($session.ssh_options | each {|word| $word | shell-quote } | str join " ") } {
            ^nix --extra-experimental-features nix-command copy ...$substitute --to $"ssh-ng://($session.destination)" $system | complete
        }
        if $copy.exit_code != 0 {
            print --stderr "nix copy failed; the end of its output:"
            print --stderr ($copy.stderr | lines | last 25 | str join "\n")
            error make { msg: $"copying ($system) to ($session.destination) failed" }
        }
        boot-next $session $system
    }
}

# Have a host download a signed system from its binary caches, and boot it next.
#
# The system need not be on this machine: only its store path travels, the host checks the signatures.
@example "Boot beta into the system GitHub Actions built for it" "update.nu fetch beta /nix/store/<hash>-nixos-system-beta-<version>"
def "main fetch" [
    host: string # Host name, like beta for beta.nix
    system: string # The store path of the system
    --user: string # Login account on the host; default the account running update.nu
    --identity: path # Private key file to log in with; default your ssh-agent and default keys
] {
    let system = parse-system-path $system
    let identity = if $identity == null { null } else { $identity | path expand }
    in-repo {
        let h = load-host $host
        let session = remote-session $h $user $identity
        print $"($session.destination) downloads ($system)"
        # NOTE; As the login account: the nix daemon substitutes from the binary caches of the host for any account.
        on-target $session "nix-store" "--realise" $system
        boot-next $session $system
    }
}
