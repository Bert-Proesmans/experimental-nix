#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#findutils nixpkgs#gnugrep nixpkgs#gnused nixpkgs#nix nixpkgs#nixos-anywhere nixpkgs#openssh nixpkgs#rage nixpkgs#git --command nu --no-config-file

# deploy.nu: provision hosts and manage the secrets of this repository. Runs from the repository root and never commits:
# review and commit what it writes, so git stays both the record and the undo.
#
# Secrets use three layers of age keys (age calls a public key a recipient, a private key an identity):
#   master key pair  only the operator holds the private key; the public keys are modules/secrets/master.recipients
#   host key pair    one per host; the private key is stored encrypted to the master public keys in
#                    modules/personality/<host>/secrets/host-key.age, the public key in host-key.recipient next to it
#   host secrets     modules/personality/<host>/secrets/<name>.age, readable with the host private key only
# The middle layer keeps rotating the master cheap: only the host private keys are re-encrypted. Hosts receive their
# secrets as systemd credentials.
#
# Plaintext secrets must never reach a place other processes or a disk can see:
#   - never in the environment or an argument list, which other processes can read through /proc;
#   - at most in a nushell variable, never exported, handed to programs on stdin:
#     `$host_private_key | rage --decrypt --identity - file.age | consumer`;
#   - as a file only when a program insists on a path (the nixos-anywhere inputs, the editor buffer): inside the private
#     run directory on the tmpfs, deleted as soon as that program is done.
#
# Environment:
#   DEPLOY_MASTER_PRIVATE_KEY_FILE  the master private key, passphrase-encrypted, made with
#                                   `rage-keygen | rage --passphrase --output <file>`; when unset, the key is prompted for
#   XDG_RUNTIME_DIR                 required; should be a tmpfs so plaintext never reaches a disk
#   EDITOR                          the editor of edit-secret, default vi
def main [] {
    help main
}

## Constants
#

const MASTER_PUBLIC_KEYS_FILE = "modules/secrets/master.recipients"
const MASTER_PUBLIC_KEYS_HEADER = "# Managed by maintainers/deploy.nu: the master public keys. The host private keys (modules/personality/*/secrets/host-key.age) are encrypted to exactly these."
# Validation patterns with one named capture: parsers return the capture, never their raw input, so only validated text
# flows on.
const HOST_NAME = '^(?<name>[a-z][a-z0-9-]*)$'
const SECRET_NAME = '^(?<name>[A-Za-z0-9_][A-Za-z0-9_-]*)$'
# Reserved: the host key pair is stored under this name, so no secret may use it.
const HOST_KEY_NAME = "host-key"

## Command wrapper
#

# Wraps every command: checks the environment, runs from the repository root, and provides a private 0700 run directory
# on the tmpfs for transient files (known_hosts, install inputs, edit buffer), removed however the command exits.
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
    let dir = ^mktemp --directory $"--tmpdir=($runtime)" deploy-XXXXXX | str trim
    try { do $body $dir } finally { rm --recursive --force $dir }
}

## Parsing
#

# The named capture of exactly one match, or fail with `error`, which must never contain a secret.
def parse-exactly [text: string, pattern: string, error: string]: nothing -> string {
    let matches = $text | parse --regex $pattern
    if ($matches | length) != 1 {
        error make { msg: $error }
    }
    $matches | first | values | first
}

## Hosts
#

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

# Resolve a secret or volume key name to its file. The name becomes a file name here and a credential name on the
# target, so it is restricted; the name of the host key pair is reserved.
def parse-secret [h: record, input: string]: nothing -> record<name: string, file: string> {
    let rule = $"a secret or volume key name of ($h.name) is letters, digits, - and _, does not start with -, and is not ($HOST_KEY_NAME): got '($input)'"
    let name = parse-exactly $input $SECRET_NAME $rule
    if $name == $HOST_KEY_NAME {
        error make { msg: $rule }
    }
    { name: $name, file: ($h.secrets_dir | path join $"($name).age") }
}

# A deployable host, from parse-host and its proesmans.deploy.manifest: the manifest fields, each secret parsed by
# parse-secret. nushell checks the shape at runtime, so a change on the Nix side fails here, before a target is touched.
# binding.sss (proesmans.encrypt.unlock.binding) stays opaque: it is only forwarded to the target as JSON.
def parse-host-manifest [h: record, manifest: record<
    facts: record<deploy: string, encrypted: bool, tpm: bool, sshHostPublicKeys: list<string>, services: record>
    secrets: list<record<name: string, rotate: string>>
    volumeKeys: list<record<name: string, role: string, generate: string, length: int, installerPath: path>>
    sshHostKeys: list<record<path: path, args: list<string>>>
    stateRoot: string
    preserved: record<directories: list<record<path: string, mode: string>>, files: list<string>>
    binding: oneof<nothing, record<sss: oneof<nothing, record>, unarmed: list<string>>>
>]: nothing -> record {
    if $manifest.facts.deploy == "none" {
        error make { msg: $"($h.name) has `deploy = \"none\"`: not a deployable host" }
    }
    let with_file = {|entry| $entry | merge (parse-secret $h $entry.name) }
    let secrets = $manifest.secrets | each $with_file
    let volume_keys = $manifest.volumeKeys | each $with_file
    $h | merge $manifest | merge { secrets: $secrets, volumeKeys: $volume_keys }
}

def load-host [name: string]: nothing -> record {
    let h = parse-host $name
    parse-host-manifest $h (^nix-instantiate --eval --strict --json $h.entrypoint --attr system.config.proesmans.deploy.manifest | from json)
}

# Hosts with an entrypoint <host>.nix and a deploy fact other than none.
def deployable-hosts []: nothing -> list<string> {
    ^nix-instantiate --eval --strict --json --expr "import ./modules/facts/facts.nix { }"
    | from json
    | transpose host facts
    | where {|row| $row.facts.deploy != "none" and ($"($row.host).nix" | path exists) }
    | each {|row| $row.host }
}

# The secrets to push to the host. Fails before the target is touched when one was never created.
def parse-deliverable-secrets [h: record]: nothing -> list<record<name: string, file: string>> {
    $h.secrets | each {|declared_secret|
        if not ($declared_secret.file | path exists) {
            error make { msg: $"($declared_secret.file) is missing: create it with deploy.nu edit-secret ($h.name) ($declared_secret.name)" }
        }
        { name: $declared_secret.name, file: $declared_secret.file }
    }
}

# Merge values into the host's discovered.json; each step owns its keys, so steps never clobber each other.
def record-discovered [h: record, values: record] {
    let existing = if ($h.discovered_file | path exists) { open $h.discovered_file } else { {} }
    $existing | merge $values | to json --indent 2 | save --force $h.discovered_file
}

## Secrets
#

# The public keys of a recipients file: every line but blanks and # comments, unvalidated; rage rejects bad keys when it
# uses them.
def read-age-recipients-file [file: path]: nothing -> list<string> {
    open --raw $file | lines | where {|line| $line != "" and not ($line | str starts-with "#") }
}

# A key pair from its private key. rage-keygen derives the public key and so validates the private key; its error is
# replaced by one naming `what`, so the private key can never be echoed in a message.
def age-key-pair [private_key: string, what: string]: nothing -> record<private: string, public: string> {
    let public_key = try { $private_key | ^rage-keygen -y | str trim } catch { error make { msg: $"($what) is not an age private key" } } # -y: derive the public key
    { private: $private_key, public: $public_key }
}

# Unlock the master key pair from DEPLOY_MASTER_PRIVATE_KEY_FILE (rage asks for its passphrase) or a prompt, and refuse a
# key not listed in the master public keys file. With --optional, Enter returns null for a lost key.
def unlock-master [--optional]: nothing -> any {
    let master_private_key = if ($env.DEPLOY_MASTER_PRIVATE_KEY_FILE? | is-not-empty) {
        ^rage --decrypt $env.DEPLOY_MASTER_PRIVATE_KEY_FILE
    } else {
        let typed = input --suppress-output (if $optional { "current master private key (Enter when it is lost): " } else { "master private key: " })
        if $optional and $typed == "" {
            return null
        }
        $typed
    }
    let master = age-key-pair $master_private_key "the master private key"
    let allowed_master_public_keys = read-age-recipients-file $MASTER_PUBLIC_KEYS_FILE
    if $master.public not-in $allowed_master_public_keys {
        error make { msg: $"the public key of this master private key, ($master.public), is not one of the master public keys in ($MASTER_PUBLIC_KEYS_FILE): ($allowed_master_public_keys | str join ', ')" }
    }
    $master
}

# Write a host key pair into dir: the private key encrypted to the master public keys, the public key in plain text.
# Writing to a dir other than the host secrets folder stages a replacement.
def save-host-key-pair [dir: path, host_private_key: string, master_public_keys_file: path] {
    let encrypted_host_private_key_file = $dir | path join $"($HOST_KEY_NAME).age"
    let host_public_key_file = $dir | path join $"($HOST_KEY_NAME).recipient"
    let host_public_key = $host_private_key | ^rage-keygen -y | str trim # -y: derive the public key
    $host_private_key | encrypt-to $encrypted_host_private_key_file $master_public_keys_file
    $"($host_public_key)\n" | save --force $host_public_key_file
}

# Decrypt the host private key, and refuse it when it does not match the committed host public key: the secrets are
# encrypted to that public key, so a mismatched private key could not open them.
def open-host-private-key [h: record, master: record<private: string, public: string>]: nothing -> string {
    let host_private_key = decrypt-as $h.host_private_key_file $master.private | collect
    let derived_host_public_key = $host_private_key | ^rage-keygen -y | str trim # -y: derive the public key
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
        error make { msg: $"($MASTER_PUBLIC_KEYS_FILE) is missing: run deploy.nu reset-all-secrets to set up the master key pair" }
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
        ^mv --force $partial_file $encrypted_file
    } finally {
        rm --force $partial_file
    }
}

# A random value for a volume key, in the format of its `generate`.
def new-volume-key [volume_key: record]: nothing -> string {
    if $volume_key.generate == "passphrase" {
        random chars --length $volume_key.length
    } else {
        random binary $volume_key.length | encode hex --lower
    }
}

# git is the undo of a failed rotation, so it has to be clean where the rotation writes.
def git-guard [] {
    let dirty = ^git status --porcelain -- $MASTER_PUBLIC_KEYS_FILE ':(glob)modules/personality/*/secrets/**' | str trim
    if ($dirty | is-not-empty) {
        error make { msg: "commit or restore the changes to modules/secrets/master.recipients and modules/personality/*/secrets first: git is the undo of a failed run" }
    }
}

## SSH
#
# NOTE; ssh cannot pass an argument list: the client joins the words into one string, and the remote login shell splits
# it again (`$SHELL -c <string>`). That is the protocol, not a choice of deploy.nu.
#
# REF; RFC 4254 section 6.5 (the "exec" request), sshd(8) LOGIN PROCESS
#
# WARN; So every word sent must survive that round trip unchanged: only words written in this file, secret names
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

# Log in to the installer; ssh-run-as-root runs inside the installed system mounted at /mnt. Host keys are not pinned
# because the installer makes new ones on every boot.
# Each run makes a throwaway login key in the run directory and authorizes it with ssh-copy-id. ssh-copy-id logs in with
# your own keys (an ssh-agent or your default identities), or else asks once for the password you set for the account on
# the installer console (passwd). nixos-anywhere uses the same key and later copies it to root, so nothing asks again.
def installer-session [installer: string, dir: path]: nothing -> record {
    let options = ["-o" "ConnectTimeout=10" "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=no" "-o" "LogLevel=ERROR"]
    let identity = $dir | path join "installer-login"
    # WARN; Never hand nixos-anywhere a key of yours: the bootstrap ISO already trusts it via /etc/ssh/authorized_keys.d,
    # so its ssh-copy-id writes nothing to ~/.ssh/authorized_keys, and its `cp ~/.ssh/authorized_keys /root/.ssh || true`
    # leaves root without a key. A fresh key always gets written.
    ^ssh-keygen -q -t ed25519 -N "" -C "deploy.nu installer login" -f $identity # -N "": no passphrase
    let session = {
        # NOTE; BatchMode fails instead of prompting, so a login key that was not authorized surfaces as an error.
        ssh: ["ssh" "-o" "BatchMode=yes" "-o" "IdentitiesOnly=yes" "-i" $identity ...$options $installer]
        as_root: ["sudo" "--non-interactive" "/run/current-system/sw/bin/nixos-enter" "--root" "/mnt" "--"]
        bin: "/nix/var/nix/profiles/system/sw/bin"
        identity: $identity
    }
    print $"Authorizing a login key on ($installer): without a key of yours it accepts, type the password you set for the account \(passwd on the installer console)"
    # WARN; ssh-copy-id needs ~/.ssh for scratch files, so it runs with HOME in the run directory. ssh reads ~/.ssh from
    # the password database, not HOME, so your own keys still log in.
    let copy_home = $dir | path join "ssh-copy-id-home"
    mkdir ($copy_home | path join ".ssh")
    with-env { HOME: $copy_home } { ^ssh-copy-id -i $identity ...$options $installer }
    if (do { ssh-run $session "true" } | complete).exit_code != 0 {
        error make { msg: $"ssh to ($installer) failed with the login key that ssh-copy-id authorized" }
    }
    $session
}

# Log in to the running host (ssh destination login) with your own keys (an ssh-agent or default identities; BatchMode
# never prompts), trusting only its committed sshd host keys. The account needs passwordless sudo.
def host-session [h: record, login: string, dir: path]: nothing -> record {
    let keys = $h.facts.sshHostPublicKeys
    if ($keys | is-empty) {
        error make { msg: $"($h.name) has no recorded sshd host keys: install records them" }
    }
    let known_hosts = $dir | path join $"($h.name).known_hosts"
    $keys | each {|key| $"($h.name) ($key)\n" } | str join | save --force $known_hosts
    {
        ssh: [
            "ssh" "-o" "ConnectTimeout=10" "-o" "BatchMode=yes"
            "-o" $"UserKnownHostsFile=($known_hosts)" "-o" "GlobalKnownHostsFile=/dev/null"
            "-o" "StrictHostKeyChecking=yes" "-o" $"HostKeyAlias=($h.name)" $login
        ]
        as_root: ["sudo" "--non-interactive"]
        bin: "/run/current-system/sw/bin"
    }
}

def connect [h: record, target: string, installer: bool, dir: path]: nothing -> record {
    if $installer {
        installer-session $target $dir
    } else {
        host-session $h $target $dir
    }
}

## Steps on a target
#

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

# Write the unlock metadata: the thumbprint of a tang server, the tang keyslot on the keys volume of an encrypted host.
# known_host_private_key: the host private key, or null to open it only when the root key is needed.
def update-unlock [h: record, session: record, known_host_private_key: any] {
    if "tang" in ($h.facts.services | columns) {
        let thumbprint = ssh-run-as-root $session tang-arm | str trim
        record-discovered $h { tangThumbprint: $thumbprint }
        print $"Recorded the tang thumbprint of ($h.name): commit discovered.json, then run deploy.nu update-unlock for the other hosts of its domain"
    }
    if not $h.facts.encrypted {
        return
    }
    if ($h.binding.unarmed | is-not-empty) {
        print $"No tang thumbprint recorded yet, so left out for ($h.name): ($h.binding.unarmed | str join ', ')"
    }
    if $h.binding.sss == null {
        print $"Fewer tang servers than the unlock threshold have a recorded thumbprint: the volumes of ($h.name) keep the recovery key only. Run deploy.nu update-unlock for the tang servers of its domain, then for ($h.name)"
    } else {
        # NOTE; The recovery passphrase authorizes the rebind and stays valid. sss is JSON, so it travels as base64.
        let root_volume_key = $h.volumeKeys | where {|volume_key| $volume_key.role == "root" } | first
        if not ($root_volume_key.file | path exists) {
            error make { msg: $"($root_volume_key.file) is missing: ($h.name) runs with a root key that is not in the repository, restore the file" }
        }
        let host_private_key = if $known_host_private_key == null { host-private-key $h } else { $known_host_private_key }
        let encoded_sss = $h.binding.sss | to json --raw | encode base64
        decrypt-as $root_volume_key.file $host_private_key | ssh-run-as-root $session deploy-rebind-volumes $encoded_sss
    }
}

# Record what the target reports (NICs, virtualization) in discovered.json, which is generated, never edited by hand.
# A NIC is an ethernet interface with a parent bus (PCI, vmbus, usb; not bridges, tunnels, veth), keyed by name, with the
# permanent MAC when the driver reports it.
def record-hardware [h: record, session: record] {
    # WARN; Assumes the installer names NICs like the installed system when both run the same kernel and udev rules.
    let nics = ssh-run $session ip -details -json link
        | from json
        | where {|nic| $nic.link_type == "ether" and ($nic.parentbus? != null) }
        | reduce --fold {} {|nic, found| $found | merge { ($nic.ifname): { mac: ($nic.permaddr? | default $nic.address) } } }
    # NOTE; Exits 1 with "none" on bare metal, which is a valid answer.
    let virtualization = ssh-probe $session systemd-detect-virt | get stdout | str trim
    record-discovered $h { nics: $nics, virtualization: $virtualization }
}

# Generate a host key from the manifest at its path below tree; returns the public key as "<type> <base64>", without the
# comment.
def new-ssh-host-key [tree: path, key: record]: nothing -> string {
    let file = $tree | path join ($key.path | str trim --left --char "/")
    mkdir ($file | path dirname)
    ^ssh-keygen -q ...$key.args -N "" -f $file # -N "": no passphrase
    ^ssh-keygen -y -f $file | str trim | split row " " | first 2 | str join " " # -y: print the public key of the private key file
}

# The installed root has no preservation mounts before its first boot. Recreate them below /mnt (directories as bind
# mounts, files as symlinks), so nixos-install and the helpers in nixos-enter find the state at the usual paths. The
# reboot drops them.
def bind-preserved [h: record, session: record] {
    for directory in $h.preserved.directories {
        let source = $"/mnt($h.stateRoot)($directory.path)"
        let target = $"/mnt($directory.path)"
        ssh-run $session sudo --non-interactive install --directory --mode $directory.mode $source $target
        ssh-run $session sudo --non-interactive mount --bind $source $target
    }
    for file in $h.preserved.files {
        let target = $"/mnt($file)"
        ssh-run $session sudo --non-interactive mkdir --parents ($target | path dirname)
        ssh-run $session sudo --non-interactive ln --symbolic --force --no-dereference $"($h.stateRoot)($file)" $target
    }
}

## Commands
#

# Provision a machine booted from the bootstrap ISO: install, finish the system before its first boot, reboot into it.
#
# Flow:
#   1. Locally, before the target is touched: make the host key pair and the volume keys when they are missing (asks for
#      your master private key when existing keys must be decrypted), build the disko script and the system.
#   2. Log in to the installer with a login key made for this run; ssh-copy-id authorizes it with
#      your own key, or asks for the password of the account once. Check that it is the installer, and that it has a TPM
#      when the facts say so.
#   3. nixos-anywhere partitions, deploy.nu binds the preserved paths below /mnt, nixos-anywhere installs. Its plaintext
#      inputs (volume keys, sshd and initrd host keys, machine-id) are staged in the private run directory and deleted as
#      soon as it is done.
#   4. In the installed system, still mounted at /mnt: record the sshd host keys, push the secrets, write the unlock
#      metadata, record the hardware.
#   5. Reboot into the installed system.
# When a step of 4 fails, the installed system stays mounted: retry it with push-secrets --installer, update-unlock
# --installer or record-hardware --installer, then reboot the installer by hand.
@example "Provision beta on the booted bootstrap ISO" "deploy.nu install beta nixos@bootstrap.local"
def "main install" [
    host: string # Host entrypoint at the repository root, <host>.nix
    installer: string # ssh destination of the booted installer, passed to ssh as is, like nixos@bootstrap.local
] {
    in-repo {|tmpdir|
        # 1. Local work.
        let h = load-host $host
        let secrets = parse-deliverable-secrets $h
        # NOTE; Without volume keys or secrets there is nothing to decrypt: no host key pair, no master private key.
        # Otherwise the host key pair is made when missing: new volume keys are encrypted to it.
        let host_private_key = if ($h.volumeKeys | is-empty) and ($secrets | is-empty) {
            null
        } else {
            let host_private_key = host-private-key $h
            for volume_key in $h.volumeKeys {
                if not ($volume_key.file | path exists) {
                    new-volume-key $volume_key | encrypt-to $volume_key.file $h.host_public_key_file
                    print $"Generated ($volume_key.name) of ($h.name): commit ($volume_key.file)"
                }
            }
            $host_private_key
        }
        print $"Building ($h.name)"
        let disko = ^nix-build $h.entrypoint --attr system.config.system.build.diskoScript --no-out-link | str trim
        let toplevel = ^nix-build $h.entrypoint --attr system.config.system.build.toplevel --no-out-link | str trim

        # 2. The installer.
        let installer_session = installer-session $installer $tmpdir
        let os_release = ssh-run $installer_session cat /etc/os-release | lines
        if not ($os_release | any {|line| $line =~ '^VARIANT_ID=.*installer' }) {
            error make { msg: $"($installer) is not a NixOS installer: boot the bootstrap ISO" }
        }
        # NOTE; The credentials are sealed to the TPM; fail now, not after the install.
        if $h.facts.tpm and (ssh-probe $installer_session test -c /dev/tpmrm0).exit_code != 0 {
            error make { msg: $"($installer) has no TPM 2.0 \(/dev/tpmrm0), and the facts of ($h.name) say it has one" }
        }

        # 3. nixos-anywhere's plaintext inputs, deleted when it ends.
        let stage = $tmpdir | path join "install"
        # NOTE; extra-files is copied into the installed root, modes kept, before nixos-install runs, so the boot entries already
        # carry this machine-id.
        let tree = $stage | path join "extra-files"
        # NOTE; Host state lives below the state root; bind-preserved shows it at the usual paths before nixos-install.
        let state_tree = $tree | path join ($h.stateRoot | str trim --left --char "/")
        let machine_id_file = $state_tree | path join "etc" "machine-id"
        mkdir ($machine_id_file | path dirname)
        let machine_id = random uuid | str replace --all "-" ""
        $"($machine_id)\n" | save $machine_id_file
        let sshd_public_keys = $h.sshHostKeys | each {|ssh_host_key| new-ssh-host-key $state_tree $ssh_host_key }
        ^find $tree -type d -exec chmod 0755 "{}" +
        ^chmod 0444 $machine_id_file
        let disk_keys_dir = $stage | path join "disk-keys"
        mkdir $disk_keys_dir
        let disk_key_args = $h.volumeKeys | each {|volume_key|
            let plaintext_file = $disk_keys_dir | path join $volume_key.name
            decrypt-as $volume_key.file $host_private_key | save --raw $plaintext_file
            ["--disk-encryption-keys" $volume_key.installerPath $plaintext_file]
        } | flatten
        let substitute = if $h.facts.deploy == "push" { ["--no-substitute-on-destination"] } else { [] }
        print $"Installing ($h.name) with machine-id ($machine_id)"
        # WARN; Keep kexec in --phases: without it nixos-anywhere logs in as root right away, which has no key on the ISO. On
        # the installer the phase is a no-op.
        try {
            ^nixos-anywhere --phases kexec,disko -i $installer_session.identity ...$substitute ...$disk_key_args --store-paths $disko $toplevel $installer
            bind-preserved $h $installer_session
            ^nixos-anywhere --phases kexec,install -i $installer_session.identity ...$substitute --extra-files $tree --store-paths $disko $toplevel $installer
        } finally {
            rm --recursive --force $stage
        }

        # 4. The installed system, before its first boot. sshd host keys first: every later session verifies them.
        record-discovered $h { sshHostPublicKeys: $sshd_public_keys }
        print $"Recorded the sshd host keys of ($h.name): commit discovered.json"
        deliver-secrets $h $secrets $installer_session $host_private_key
        update-unlock $h $installer_session $host_private_key
        record-hardware $h $installer_session
        print $"Recorded the hardware of ($h.name): commit discovered.json"

        # 5. First boot.
        ^nixos-anywhere --phases kexec,reboot -i $installer_session.identity --store-paths $disko $toplevel $installer
    }
}

# Deliver the secrets of the host as systemd credentials (proesmans.secrets) and remove the ones the configuration no
# longer names; run after edit-secret to roll a new value out. Targets the running host, or with --installer the installer
# with the installed system mounted at /mnt. Asks for your master private key only when the host has secrets.
@example "Push the secrets of builder" "deploy.nu push-secrets builder builder.local"
def "main push-secrets" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh destination of the running host, or of the installer with --installer; passed to ssh as is
    --installer # The target is the installer, with the installed system mounted at /mnt
] {
    in-repo {|tmpdir|
        let h = load-host $host
        let secrets = parse-deliverable-secrets $h
        let session = connect $h $target $installer $tmpdir
        let host_private_key = if ($secrets | is-empty) { null } else { host-private-key $h }
        deliver-secrets $h $secrets $session $host_private_key
    }
}

# Write the unlock metadata of a host (modules/encrypt/unlock):
#   - a tang server makes its keys when it has none and records their thumbprint in discovered.json, which the other
#     hosts of its domain pin when they bind;
#   - an encrypted host gets a keyslot for the tang servers of its domain on its keys volume, so it unlocks unattended.
#     The keyslot is replaced, so rerun when the tang servers change; servers without a thumbprint are skipped and
#     reported.
# Asks for your master private key when binding: the recovery passphrase authorizes the change. Targets the running
# host, or with --installer the installer with the installed system mounted at /mnt.
@example "Bind beta to the tang servers of its domain" "deploy.nu update-unlock beta beta.local"
def "main update-unlock" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh destination of the running host, or of the installer with --installer; passed to ssh as is
    --installer # The target is the installer, with the installed system mounted at /mnt
] {
    in-repo {|tmpdir|
        let h = load-host $host
        if (not $h.facts.encrypted) and ("tang" not-in ($h.facts.services | columns)) {
            error make { msg: $"($h.name) has no tang fact and is not encrypted: it has no unlock metadata" }
        }
        update-unlock $h (connect $h $target $installer $tmpdir) null
    }
}

# Record the MAC address of every physical NIC and the virtualization in modules/personality/<host>/discovered.json.
# Works on the installer (--installer) and the installed system.
@example "Record the facts of the installed builder" "deploy.nu record-hardware builder builder.local"
def "main record-hardware" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh destination of the running host, or of the installer with --installer; passed to ssh as is
    --installer # The target is the installer
] {
    in-repo {|tmpdir|
        let h = load-host $host
        record-hardware $h (connect $h $target $installer $tmpdir)
        print $"Recorded what ($target) reports in ($h.discovered_file): commit it"
    }
}

# Create or edit one secret of a host in $env.EDITOR, stored encrypted to the host public key in
# modules/personality/<host>/secrets/<name>.age. Creates the host key pair when missing, otherwise asks for your master
# private key. The editor works on a decrypted copy in the private run directory, deleted when it exits; its own swap and
# backup files are its business. A trailing newline is not part of the value.
@example "Replace the log webhook URL of builder" "deploy.nu edit-secret builder discord-log-webhook"
def "main edit-secret" [
    host: string # The folder modules/personality/<host> that holds the secret
    name: string # The name of the secret, its file is secrets/<name>.age in that folder
] {
    in-repo {|tmpdir|
        let h = parse-host $host
        let secret = parse-secret $h $name
        let host_private_key = host-private-key $h
        let plaintext_buffer = $tmpdir | path join $secret.name
        if ($secret.file | path exists) {
            decrypt-as $secret.file $host_private_key | save --raw $plaintext_buffer
        } else {
            touch $plaintext_buffer
        }
        let checksum_before_edit = open --raw $plaintext_buffer | hash sha256
        let editor = $env.EDITOR? | default "vi" | split row " " | where {|word| $word != "" }
        run-external ...$editor $plaintext_buffer
        # NOTE; Editors append a newline: strip it so it is neither part of the value nor a change.
        let new_value = open --raw $plaintext_buffer | str replace --regex '\r?\n$' ''
        if ($new_value | hash sha256) == $checksum_before_edit {
            print $"($secret.file) unchanged"
            return
        }
        if ($new_value | is-empty) {
            error make { msg: $"empty secret, ($secret.file) kept" }
        }
        $new_value | encrypt-to $secret.file $h.host_public_key_file
        print $"Wrote ($secret.file): commit it, then deploy.nu push-secrets ($h.name) <target>"
    }
}

# Replace the host key pair of a host and re-encrypt its secrets to the new host public key. Asks for your master private
# key. Everything is staged before a file is replaced, so a failure leaves the repository untouched.
@example "Replace the host key pair of builder" "deploy.nu rotate-host-key-pair builder"
def "main rotate-host-key-pair" [
    host: string # The folder modules/personality/<host> that holds the host key pair
] {
    in-repo {|tmpdir|
        git-guard
        let h = parse-host $host
        if not ($h.host_private_key_file | path exists) {
            error make { msg: $"($h.name) has no host key pair yet: edit-secret or install makes it" }
        }
        let old_host_private_key = open-host-private-key $h (unlock-master)
        let new_host_private_key = ^rage-keygen e> /dev/null
        let staged_secrets_dir = $tmpdir | path join "rotate"
        mkdir $staged_secrets_dir
        save-host-key-pair $staged_secrets_dir $new_host_private_key $MASTER_PUBLIC_KEYS_FILE
        let new_host_public_key_file = $staged_secrets_dir | path join $"($HOST_KEY_NAME).recipient"
        for encrypted_file in (glob $"($h.secrets_dir)/*.age") {
            let file_name = $encrypted_file | path basename
            if $file_name != $"($HOST_KEY_NAME).age" {
                decrypt-as $encrypted_file $old_host_private_key | encrypt-to ($staged_secrets_dir | path join $file_name) $new_host_public_key_file
            }
        }
        # Everything is staged: replace.
        for staged_file in (ls $staged_secrets_dir) {
            ^mv --force $staged_file.name $h.secrets_dir
        }
        print $"Replaced the host key pair of ($h.name): commit ($h.secrets_dir). The old host private key still opens older copies of these files in git history"
    }
}

# Replace the master key pair: re-encrypt the host private keys to the new master public keys; the secrets stay as they
# are, thanks to the host key layer. Asks for the current master private key and a new one, or takes the new master
# public keys from --new-master-public-keys (several, or hardware keys). Commits nothing; git undoes a run that failed
# halfway.
@example "Swap the master key pair" "deploy.nu rotate-master-key-pair"
def "main rotate-master-key-pair" [
    --new-master-public-keys: path # A file of new master public keys (age recipients), one per line, instead of a new master private key that is asked for
] {
    # Expand before the run changes to the repository root.
    let new_master_public_keys_file = if $new_master_public_keys == null { null } else { $new_master_public_keys | path expand }
    in-repo {|tmpdir|
        git-guard
        let old_master = unlock-master
        let old_master_public_keys = read-age-recipients-file $MASTER_PUBLIC_KEYS_FILE
        let new_master_public_keys = if $new_master_public_keys_file == null {
            [(age-key-pair (input --suppress-output "new master private key: ") "the new master private key").public]
        } else {
            let listed_public_keys = read-age-recipients-file $new_master_public_keys_file
            if ($listed_public_keys | is-empty) or (("" | ^rage --encrypt --recipients-file $new_master_public_keys_file --output /dev/null | complete).exit_code != 0) {
                error make { msg: $"($new_master_public_keys_file) holds no valid age public keys" }
            }
            $listed_public_keys
        }
        if ($new_master_public_keys | sort) == ($old_master_public_keys | sort) {
            error make { msg: "the new master public keys are the current ones" }
        }
        let staged_master_public_keys_file = $tmpdir | path join "master.recipients"
        let master_public_keys_file_contents = [$MASTER_PUBLIC_KEYS_HEADER ...$new_master_public_keys] | str join "\n" | $"($in)\n"
        $master_public_keys_file_contents | save --force $staged_master_public_keys_file
        for encrypted_host_private_key_file in (glob $"modules/personality/*/secrets/($HOST_KEY_NAME).age") {
            decrypt-as $encrypted_host_private_key_file $old_master.private | encrypt-to $encrypted_host_private_key_file $staged_master_public_keys_file
        }
        $master_public_keys_file_contents | save --force $MASTER_PUBLIC_KEYS_FILE
        print $"Master public keys are now ($new_master_public_keys | str join ', '): commit ($MASTER_PUBLIC_KEYS_FILE) and modules/personality/*/secrets. The old master private key and the git history still open the old host private keys: use reset-all-secrets when it leaked."
    }
}

# Start all secrets over: for the first setup, or when the master private key leaked or is lost. Asks for the current
# master private key (Enter when it is lost) and a new one, then for every deployable host:
#   - makes a new host key pair;
#   - asks again for every third-party secret (proesmans.secrets), printing where to rotate it; Enter keeps the current
#     value when the current master private key still opens it;
#   - generates every volume key again.
# Then it replaces every secrets folder, deleting the files no host names. Commits nothing. Uncommitted secret changes
# are refused so git can undo a run that fails halfway, and everything is staged before anything is deleted.
# Deployed hosts keep their old secrets and volume keys: reinstall the hosts listed at the end.
@example "Create the secrets, or start them over" "deploy.nu reset-all-secrets"
def "main reset-all-secrets" [] {
    in-repo {|tmpdir|
        git-guard
        let old_master = if ($MASTER_PUBLIC_KEYS_FILE | path exists) { unlock-master --optional } else { null }
        let new_master = age-key-pair (input --suppress-output "new master private key: ") "the new master private key"
        if $old_master != null and $old_master.public == $new_master.public {
            error make { msg: "the new master private key is the current one" }
        }
        let stage = $tmpdir | path join "reset"
        mkdir $stage
        let staged_master_public_keys_file = $stage | path join "master.recipients"
        [$MASTER_PUBLIC_KEYS_HEADER $new_master.public] | str join "\n" | $"($in)\n" | save --force $staged_master_public_keys_file
        let hosts = deployable-hosts | each {|name| load-host $name }
        mut unset_secrets = []
        for h in $hosts {
            let staged_secrets_dir = $stage | path join $h.name
            mkdir $staged_secrets_dir
            save-host-key-pair $staged_secrets_dir (^rage-keygen e> /dev/null) $staged_master_public_keys_file
            let new_host_public_key_file = $staged_secrets_dir | path join $"($HOST_KEY_NAME).recipient"
            let old_host_private_key = if $old_master != null and ($h.host_private_key_file | path exists) {
                open-host-private-key $h $old_master
            } else {
                null
            }
            for declared_secret in $h.secrets {
                print $"($declared_secret.file): ($declared_secret.rotate)"
                let can_keep_old_value = $old_host_private_key != null and ($declared_secret.file | path exists)
                let new_value = input --suppress-output (if $can_keep_old_value { "new value (Enter keeps the current value): " } else { "new value (Enter leaves it unset): " })
                let staged_encrypted_secret_file = $staged_secrets_dir | path join $"($declared_secret.name).age"
                if $new_value != "" {
                    $new_value | encrypt-to $staged_encrypted_secret_file $new_host_public_key_file
                } else if $can_keep_old_value {
                    decrypt-as $declared_secret.file $old_host_private_key | encrypt-to $staged_encrypted_secret_file $new_host_public_key_file
                } else {
                    $unset_secrets = $unset_secrets | append $"($h.name) ($declared_secret.name)"
                }
            }
            for volume_key in $h.volumeKeys {
                let staged_encrypted_volume_key_file = $staged_secrets_dir | path join $"($volume_key.name).age"
                new-volume-key $volume_key | encrypt-to $staged_encrypted_volume_key_file $new_host_public_key_file
            }
        }

        # Everything is answered: replace.
        for host_secrets_dir in (glob modules/personality/*/secrets) {
            rm --recursive --force $host_secrets_dir
        }
        for h in $hosts {
            ^mv ($stage | path join $h.name) $h.secrets_dir
        }
        ^mv --force $staged_master_public_keys_file $MASTER_PUBLIC_KEYS_FILE

        print $"Master public key is now ($new_master.public): commit ($MASTER_PUBLIC_KEYS_FILE) and modules/personality/*/secrets"
        if ($unset_secrets | is-not-empty) {
            print $"Not set, add them with deploy.nu edit-secret <host> <name>: ($unset_secrets | str join ', ')"
        }
        # WARN; Assumes a host with a discovered.json was deployed.
        let deployed = $hosts | where {|h| $h.discovered_file | path exists } | get name
        if ($deployed | is-not-empty) {
            print $"Installed with the old secrets and volume keys, reinstall them: ($deployed | str join ', ')"
        }
    }
}
