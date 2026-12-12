#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#findutils nixpkgs#gnugrep nixpkgs#gnused nixpkgs#nix nixpkgs#nixos-anywhere nixpkgs#openssh nixpkgs#rage --command nu --no-config-file

# deploy.nu: provision new hosts of this repository. Works on the repository root (parent of
# maintainers/); commits nothing: review and commit what it writes.
#
# Secrets are age files in three levels (age calls a public key a recipient, a private key an identity):
#   master key pair  the private key is held by the operator; the public keys are modules/secrets/master.recipients
#   host key pair    the private key is modules/personality/<host>/secrets/host-key.age, encrypted to the master public
#                    keys; the public key is host-key.recipient next to it
#   host secrets     modules/personality/<host>/secrets/<name>.age, encrypted to the host public key only
# Hosts get their secrets as systemd credentials.
#
# Rules for a plaintext secret:
#   - it never goes into the environment block or an argument list;
#   - it may sit in a nushell variable (never exported) for one command run, and reaches programs on stdin:
#     `$host_private_key | rage --decrypt --identity - file.age | consumer`;
#   - a plaintext file exists only where a program needs a path (the nixos-anywhere inputs): in the
#     private run directory on the tmpfs, deleted as soon as that program is done.
#
# Environment:
#   DEPLOY_MASTER_PRIVATE_KEY_FILE  the master private key, passphrase-encrypted, made with
#                                   `rage-keygen | rage --passphrase -o <file>`; without it, it is asked for
#   XDG_RUNTIME_DIR                 must be set; should be a tmpfs, anything else asks for confirmation
def main [] {
    help main
}

# ============================================================ constants

const MASTER_PUBLIC_KEYS_FILE = "modules/secrets/master.recipients"
# Parse patterns: one named capture each; the parsers build their result from it, never from their input.
const HOST_NAME = '^(?<name>[a-z][a-z0-9-]*)$'
const SECRET_NAME = '^(?<name>[A-Za-z0-9_][A-Za-z0-9_-]*)$'
# Reserved secret name: secrets/host-key.age is the encrypted host private key, secrets/host-key.recipient its public key.
const HOST_KEY_NAME = "host-key"

# ============================================================ command wrapper

# Every command runs its body in here: environment checks, the repository root as working directory, and a private 0700
# run directory on the tmpfs (known_hosts, staged install inputs), removed on every exit path.
def in-repo [body: closure] {
    if (debug experimental-options | where {|option| $option.identifier == "pipefail" and $option.enabled } | is-empty) {
        error make { msg: "deploy.nu needs nushell 0.114.0 or later with the pipefail experimental option on: a failing rage must fail the pipe it feeds" }
    }
    let runtime = $env.XDG_RUNTIME_DIR?
    if ($runtime | is-empty) {
        error make { msg: "XDG_RUNTIME_DIR is not set" }
    }
    if (^stat --file-system --format %T $runtime | str trim) != "tmpfs" {
        print --stderr $"warning: ($runtime) is not a tmpfs: secrets and private host keys would reach a disk"
        if (input "continue anyway? [y/N] " | str trim | str lowercase) not-in ["y" "yes"] {
            error make { msg: "aborted: XDG_RUNTIME_DIR is not a tmpfs" }
        }
    }
    # Resolve against the operator's working directory before cd leaves it.
    if ($env.DEPLOY_MASTER_PRIVATE_KEY_FILE? | is-not-empty) {
        $env.DEPLOY_MASTER_PRIVATE_KEY_FILE = $env.DEPLOY_MASTER_PRIVATE_KEY_FILE | path expand
    }
    cd ($env.FILE_PWD | path dirname)
    let dir = ^mktemp --directory -p $runtime deploy-XXXXXX | str trim
    try { do $body $dir } finally { rm --recursive --force $dir }
}

# ============================================================ parsing

# The named capture of exactly one match, or fail with `error`, which must never contain a secret.
def parse-exactly [text: string, pattern: string, error: string]: nothing -> string {
    let matches = $text | parse --regex $pattern
    if ($matches | length) != 1 {
        error make { msg: $error }
    }
    $matches | first | values | first
}

# ============================================================ hosts

# Resolve a host name to every path deploy.nu touches for it. The name ends up in file paths, so only plain names with
# an entrypoint <host>.nix are accepted.
def parse-host [input: string]: nothing -> record {
    let name = parse-exactly $input $HOST_NAME $"host must be a plain name like beta, got '($input)'"
    let entrypoint = $"($name).nix"
    if not ($entrypoint | path exists) {
        error make { msg: $"($entrypoint) is not a host entrypoint of this repository" }
    }
    let dir = $"modules/personality/($name)"
    let secrets_dir = $dir | path join "secrets"
    {
        name: $name
        entrypoint: $entrypoint
        secrets_dir: $secrets_dir
        host_private_key_file: ($secrets_dir | path join $"($HOST_KEY_NAME).age")
        host_public_key_file: ($secrets_dir | path join $"($HOST_KEY_NAME).recipient")
        discovered_file: ($dir | path join "discovered.json")
    }
}

# A secret of the host, from its name: the name ends up in a file name and as a credential name on the target; the name
# of the host private key is reserved.
def parse-secret [h: record, input: string]: nothing -> record<name: string, file: string> {
    let rule = $"a secret name of ($h.name) is letters, digits, - and _, does not start with -, and is not ($HOST_KEY_NAME): got '($input)'"
    let name = parse-exactly $input $SECRET_NAME $rule
    if $name == $HOST_KEY_NAME {
        error make { msg: $rule }
    }
    { name: $name, file: ($h.secrets_dir | path join $"($name).age") }
}

# A deployable host, from parse-host and its proesmans.deploy.manifest: the manifest fields, each secret parsed by
# parse-secret. The shape is checked by nushell at runtime: a change on the Nix side fails here, before a target is
# touched.
def parse-host-manifest [h: record, manifest: record<
    facts: record<deploy: string, tpm: bool, address: string, sshHostPublicKeys: list<string>, services: record>
    secrets: list<record<name: string, rotate: string>>
    sshHostKeys: list<record<path: path, args: list<string>>>
    stateRoot: string
>]: nothing -> record {
    if $manifest.facts.deploy == "none" {
        error make { msg: $"($h.name) has `deploy = \"none\"`: not a deployable host" }
    }
    let with_file = {|entry| $entry | merge (parse-secret $h $entry.name) }
    let secrets = $manifest.secrets | each $with_file
    $h | merge $manifest | merge { secrets: $secrets }
}

def load-host [name: string]: nothing -> record {
    let h = parse-host $name
    parse-host-manifest $h (^nix-instantiate --eval --strict --json $h.entrypoint --attr system.config.proesmans.deploy.manifest | from json)
}

# The secrets to push to the host. Fails before the target is touched when one was never created.
def parse-deliverable-secrets [h: record]: nothing -> list<record<name: string, file: string>> {
    $h.secrets | each {|declared_secret|
        if not ($declared_secret.file | path exists) {
            error make { msg: $"($declared_secret.file) is missing: encrypt its value to modules/personality/($h.name)/secrets/($HOST_KEY_NAME).recipient with rage --encrypt --recipients-file" }
        }
        { name: $declared_secret.name, file: $declared_secret.file }
    }
}

# Merge values into the host's discovered.json; each step owns its keys, so steps never clobber each other.
def record-discovered [h: record, values: record] {
    let existing = if ($h.discovered_file | path exists) { open $h.discovered_file } else { {} }
    $existing | merge $values | to json --indent 2 | save --force $h.discovered_file
}

# ============================================================ secrets

# The public keys of a recipients file: every line but blanks and # comments, unvalidated; rage rejects bad keys when it
# uses them.
def read-age-recipients-file [file: path]: nothing -> list<string> {
    open --raw $file | lines | where {|line| $line != "" and not ($line | str starts-with "#") }
}

# A key pair from its private key. rage-keygen derives the public key and so validates the private key; its error is
# replaced by one naming `what`, so the private key can never be echoed in a message.
def age-key-pair [private_key: string, what: string]: nothing -> record<private: string, public: string> {
    let public_key = try { $private_key | ^rage-keygen -y | str trim } catch { error make { msg: $"($what) is not an age private key" } }
    { private: $private_key, public: $public_key }
}

# The master key pair, from DEPLOY_MASTER_PRIVATE_KEY_FILE (rage asks for its passphrase) or asked for. Its public key
# must be listed in the master public keys file.
def unlock-master []: nothing -> record<private: string, public: string> {
    let master_private_key = if ($env.DEPLOY_MASTER_PRIVATE_KEY_FILE? | is-not-empty) {
        ^rage --decrypt $env.DEPLOY_MASTER_PRIVATE_KEY_FILE
    } else {
        input --suppress-output "master private key: "
    }
    let master = age-key-pair $master_private_key "the master private key"
    let allowed_master_public_keys = read-age-recipients-file $MASTER_PUBLIC_KEYS_FILE
    if $master.public not-in $allowed_master_public_keys {
        error make { msg: $"the public key of this master private key, ($master.public), is not one of the master public keys in ($MASTER_PUBLIC_KEYS_FILE): ($allowed_master_public_keys | str join ', ')" }
    }
    $master
}

# Write a host key pair into dir: the private key encrypted to the master public keys (host-key.age) and its public key
# (host-key.recipient).
def save-host-key-pair [dir: path, host_private_key: string, master_public_keys_file: path] {
    let encrypted_host_private_key_file = $dir | path join $"($HOST_KEY_NAME).age"
    let host_public_key_file = $dir | path join $"($HOST_KEY_NAME).recipient"
    let host_public_key = $host_private_key | ^rage-keygen -y | str trim
    $host_private_key | encrypt-to $encrypted_host_private_key_file $master_public_keys_file
    $"($host_public_key)\n" | save --force $host_public_key_file
}

# Decrypt the host private key, and refuse it when it does not match the committed host public key: the secrets are
# encrypted to that public key, so a mismatched private key could not open them.
def open-host-private-key [h: record, master: record<private: string, public: string>]: nothing -> string {
    let host_private_key = decrypt-as $h.host_private_key_file $master.private | collect
    let derived_host_public_key = $host_private_key | ^rage-keygen -y | str trim
    let recorded_host_public_key = open --raw $h.host_public_key_file | str trim
    if $derived_host_public_key != $recorded_host_public_key {
        error make { msg: $"the host public key of ($h.name), ($h.host_public_key_file), does not match its host private key, ($h.host_private_key_file)" }
    }
    $host_private_key
}

# The host private key, creating the host key pair on first use. Creating it only needs the master public keys, so the
# master private key is asked for only to decrypt an existing one.
def host-private-key [h: record]: nothing -> string {
    if ($h.host_private_key_file | path exists) {
        return (open-host-private-key $h (unlock-master))
    }
    if (glob $"($h.secrets_dir)/*.age" | is-not-empty) {
        error make { msg: $"($h.secrets_dir) has secrets but no host private key ($h.host_private_key_file): restore it with git" }
    }
    if not ($MASTER_PUBLIC_KEYS_FILE | path exists) {
        error make { msg: $"($MASTER_PUBLIC_KEYS_FILE) is missing: write the public key of your master key pair \(rage-keygen -y) into it, one per line" }
    }
    let host_private_key = ^rage-keygen e> /dev/null
    save-host-key-pair $h.secrets_dir $host_private_key $MASTER_PUBLIC_KEYS_FILE
    print $"Made the host key pair of ($h.name): commit ($h.secrets_dir)"
    $host_private_key
}

# Decrypt to a byte stream, meant to be piped straight into its consumer.
def decrypt-as [encrypted_file: path, private_key: string] {
    $private_key | ^rage --decrypt --identity - $encrypted_file
}

# Encrypt stdin to every public key in public_keys_file. Writes a partial file and renames it, so an interrupted run
# never leaves a truncated .age file. Overwrites without asking.
def encrypt-to [encrypted_file: path, public_keys_file: path] {
    let plaintext = $in
    mkdir ($encrypted_file | path dirname)
    let partial_file = $"($encrypted_file).tmp"
    try {
        $plaintext | ^rage --encrypt --recipients-file $public_keys_file --output $partial_file
        ^mv -f $partial_file $encrypted_file
    } finally {
        rm --force $partial_file
    }
}

# ============================================================ ssh
# ssh cannot pass an argument list: the client joins the words into one string, and the remote login shell splits it
# again (`$SHELL -c <string>`). That is the protocol, not a choice of deploy.nu.
# REF; RFC 4254 section 6.5 (the "exec" request), sshd(8) LOGIN PROCESS
#
# So every word sent must survive that round trip unchanged: only words written in this file, secret names
# (parse-secret), base64, and credential names the target listed itself. Anything else travels on stdin or as base64.
# Options are written here and no operand starts with -, so the remote program never mistakes an operand for an option.
#
# A session describes how to reach the target:
#   ssh      the `ssh … <login>` argv
#   as_root  the argv prefix that runs a program of the target system as root
#   bin      where the target system keeps its programs

# Run argv, written in this file, as the login user; the pipeline input is its stdin.
def --wrapped ssh-run [session: record, ...argv: string] {
    run-external ...$session.ssh ...$argv
}

# Run a program of the target system as root; the pipeline input is its stdin. The programs are those of
# proesmans.deploy.helpers and the system itself.
def ssh-run-as-root [session: record, program: string, ...operands: string] {
    run-external ...$session.ssh ...$session.as_root $"($session.bin)/($program)" ...$operands
}

# Run a check whose exit code is the answer, returning the result instead of failing. Exit 255 means ssh itself failed,
# which stays an error.
def --wrapped ssh-probe [session: record, ...argv: string]: nothing -> record {
    let result = do { ssh-run $session ...$argv } | complete
    if $result.exit_code == 255 {
        error make { msg: $"ssh failed: ($result.stderr | str trim)" }
    }
    $result
}

# The ssh target of the installer, nixos@address (installed system mounted at /mnt). Only the user decides anything here;
# the address goes to ssh as is.
def parse-target [h: record, input: string]: nothing -> record<installer: bool, login: string> {
    let parts = $input | split row --number 2 "@"
    let user = if ($parts | length) == 2 { $parts | first } else { null }
    match $user {
        "nixos" => { installer: true, login: $input }
        _ => { error make { msg: $"($h.name) is installed through nixos@<installer>: got '($input)'" } }
    }
}

# Log in to the installer as nixos; ssh-run-as-root runs inside the installed system mounted at /mnt. Host keys are not
# pinned because the installer makes new ones on every boot.
# Each run makes a throwaway login key in the run directory and authorizes it with ssh-copy-id, which logs in with your
# own keys when the installer accepts one, otherwise asks for the nixos password once. nixos-anywhere uses the same key
# and later copies it to root, so nothing asks again.
# GOTCHA; never hand nixos-anywhere a key of yours: the bootstrap ISO already trusts it via /etc/ssh/authorized_keys.d,
# so its ssh-copy-id writes nothing to ~/.ssh/authorized_keys, and its `cp ~/.ssh/authorized_keys /root/.ssh || true`
# leaves root without a key. A fresh key always gets written.
# GOTCHA; ssh-copy-id needs ~/.ssh for scratch files, so it runs with HOME in the run directory. ssh reads ~/.ssh from
# the password database, not HOME, so your own keys still log in.
def installer-session [installer: string, dir: path]: nothing -> record {
    let options = ["-o" "ConnectTimeout=10" "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=no" "-o" "LogLevel=ERROR"]
    let identity = $dir | path join "installer-login"
    ^ssh-keygen -q -t ed25519 -N "" -C "deploy.nu installer login" -f $identity
    let session = {
        # BatchMode: fail instead of prompting, so a login key that was not authorized surfaces as an error.
        ssh: ["ssh" "-o" "BatchMode=yes" "-o" "IdentitiesOnly=yes" "-i" $identity ...$options $installer]
        as_root: ["sudo" "--non-interactive" "/run/current-system/sw/bin/nixos-enter" "--root" "/mnt" "--"]
        bin: "/nix/var/nix/profiles/system/sw/bin"
        identity: $identity
    }
    print $"Authorizing a login key on ($installer): without a key of yours it accepts, type the password of nixos"
    let copy_home = $dir | path join "ssh-copy-id-home"
    mkdir ($copy_home | path join ".ssh")
    with-env { HOME: $copy_home } { ^ssh-copy-id -i $identity ...$options $installer }
    if (do { ssh-run $session "true" } | complete).exit_code != 0 {
        error make { msg: $"ssh to ($installer) failed with the login key that ssh-copy-id authorized" }
    }
    $session
}

# ============================================================ steps on a target

# Push the secrets as credentials, then remove the credentials the configuration no longer names, so the host holds
# exactly what the repository declares. host_private_key is null only when there are no secrets.
def deliver-secrets [h: record, secrets: list<record<name: string, file: string>>, session: record, host_private_key: any] {
    for secret in $secrets {
        decrypt-as $secret.file $host_private_key | ssh-run-as-root $session deploy-store-credential $secret.name
        print $"Stored ($secret.name) on ($h.name)"
    }
    let secret_names = $secrets | get name
    for credential_name in (ssh-run-as-root $session deploy-list-credentials | lines) {
        if $credential_name != "" and $credential_name not-in $secret_names {
            ssh-run-as-root $session deploy-remove-credential $credential_name
            print $"Removed credential ($credential_name) from ($h.name)"
        }
    }
}

# Record what the target reports (NICs, virtualization) in discovered.json, which is generated, never edited by hand.
# A NIC is an ethernet interface with a parent bus (PCI, vmbus, usb; not bridges, tunnels, veth), keyed by name, with the
# permanent MAC when the driver reports it.
# ASSUMPTION; the installer names NICs like the installed system when both run the same kernel and udev rules.
def record-hardware [h: record, session: record] {
    let nics = ssh-run $session ip -details -json link
        | from json
        | where {|nic| $nic.link_type == "ether" and ($nic.parentbus? != null) }
        | reduce --fold {} {|nic, found| $found | merge { ($nic.ifname): { mac: ($nic.permaddr? | default $nic.address) } } }
    # Exits 1 with "none" on bare metal, which is a valid answer.
    let virtualization = ssh-probe $session systemd-detect-virt | get stdout | str trim
    record-discovered $h { nics: $nics, virtualization: $virtualization }
}

# Generate a host key from the manifest at its path below tree; returns the public key as "<type> <base64>", without the
# comment.
def new-ssh-host-key [tree: path, key: record]: nothing -> string {
    let file = $tree | path join ($key.path | str trim --left --char "/")
    mkdir ($file | path dirname)
    ^ssh-keygen -q ...$key.args -N "" -f $file
    ^ssh-keygen -y -f $file | str trim | split row " " | first 2 | str join " "
}

# ============================================================ commands

# Provision a machine booted with the bootstrap ISO: install, finish the installed system before its first boot, reboot
# into it.
#
# Flow:
#   1. Locally, before the target is touched: make the host key pair when it is missing (asks for your master private key
#      when the host key pair exists and the host has secrets), build the disko script and the system.
#   2. Log in to the installer as nixos with a login key made for this run; ssh-copy-id authorizes it with your own key, or
#      asks for the password of nixos once. Check that it is the installer, and that it has a TPM when the facts say so.
#   3. nixos-anywhere partitions and installs. Its inputs (sshd host keys, machine-id) are staged in the private run
#      directory and deleted as soon as it is done.
#   4. In the installed system, still mounted at /mnt: record the sshd host keys, push the secrets, record the hardware.
#   5. Reboot into the installed system. Afterwards the host is reached as deploy-user.
# When a step of 4 fails, the installed system stays mounted: reboot the installer by hand and install again.
@example "Provision beta on the booted bootstrap ISO" "deploy.nu install beta nixos@bootstrap.local"
def "main install" [
    host: string # Host entrypoint at the repository root, <host>.nix
    installer: string # ssh target of the booted installer, like nixos@bootstrap.local
] {
    in-repo {|tmpdir|
        # 1. Local work.
        let h = load-host $host
        let target = parse-target $h $installer
        let secrets = parse-deliverable-secrets $h
        # Null for a host without secrets: it has nothing to decrypt, so it needs no host key pair and never asks for the
        # master private key.
        let host_private_key = if ($secrets | is-empty) { null } else { host-private-key $h }
        print $"Building ($h.name)"
        let disko = ^nix-build $h.entrypoint -A system.config.system.build.diskoScript --no-out-link | str trim
        let toplevel = ^nix-build $h.entrypoint -A system.config.system.build.toplevel --no-out-link | str trim

        # 2. The installer.
        let installer_session = installer-session $target.login $tmpdir
        let os_release = ssh-run $installer_session cat /etc/os-release | lines
        if not ($os_release | any {|line| $line =~ '^VARIANT_ID=.*installer' }) {
            error make { msg: $"($target.login) is not a NixOS installer: boot the bootstrap ISO" }
        }
        # The credentials are sealed to the TPM; fail now, not after the install.
        if $h.facts.tpm and (ssh-probe $installer_session test -c /dev/tpmrm0).exit_code != 0 {
            error make { msg: $"($target.login) has no TPM 2.0 \(/dev/tpmrm0), and the facts of ($h.name) say it has one" }
        }

        # 3. nixos-anywhere's plaintext inputs, deleted when it ends.
        let stage = $tmpdir | path join "install"
        # extra-files is copied into the installed root, modes kept, before nixos-install runs, so the boot entries already
        # carry this machine-id.
        let tree = $stage | path join "extra-files"
        # Host state lives below the state root, which an ephemeral root restores at boot.
        let state_tree = $tree | path join ($h.stateRoot | str trim --left --char "/")
        let machine_id_file = $state_tree | path join "etc" "machine-id"
        mkdir ($machine_id_file | path dirname)
        let machine_id = random uuid | str replace --all "-" ""
        $"($machine_id)\n" | save $machine_id_file
        let sshd_public_keys = $h.sshHostKeys | each {|ssh_host_key| new-ssh-host-key $state_tree $ssh_host_key }
        ^find $tree -type d -exec chmod 0755 "{}" +
        ^chmod 0444 $machine_id_file
        let substitute = if $h.facts.deploy == "push" { ["--no-substitute-on-destination"] } else { [] }
        print $"Installing ($h.name) with machine-id ($machine_id)"
        # Keep kexec in --phases: without it nixos-anywhere logs in as root right away, which has no key on the ISO. On
        # the installer the phase is a no-op.
        try {
            ^nixos-anywhere --phases kexec,disko,install -i $installer_session.identity ...$substitute --extra-files $tree --store-paths $disko $toplevel $target.login
        } finally {
            rm --recursive --force $stage
        }

        # 4. The installed system, before its first boot. sshd host keys first: every later session verifies them.
        record-discovered $h { sshHostPublicKeys: $sshd_public_keys }
        print $"Recorded the sshd host keys of ($h.name): commit discovered.json"
        deliver-secrets $h $secrets $installer_session $host_private_key
        record-hardware $h $installer_session
        print $"Recorded the hardware of ($h.name): commit discovered.json"

        # 5. First boot.
        ^nixos-anywhere --phases kexec,reboot -i $installer_session.identity --store-paths $disko $toplevel $target.login
    }
}
