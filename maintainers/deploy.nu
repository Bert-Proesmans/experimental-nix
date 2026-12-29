#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#findutils nixpkgs#gnugrep nixpkgs#gnused nixpkgs#nix nixpkgs#nixos-anywhere nixpkgs#openssh nixpkgs#rage nixpkgs#git --command nu --no-config-file

# Secrets work like boxes in boxes:
#   master key pair -> host key pair -> host secret
# The master key opens the host key; the host key opens the secrets of that host.

# Provision hosts and manage the secrets of this repository. Run it inside a checkout of the repository.
#
# Environment:
#   DEPLOY_MASTER_PRIVATE_KEY_FILE  the passphrase-encrypted master private key; opens host private keys and volume keys
#   XDG_RUNTIME_DIR                 required; a tmpfs, so plaintext never reaches a disk
#   EDITOR                          the editor of edit-secret, default vi
def main [] {
    help main
}

## Constants
#

# An age recipients file, one key per line, so several master keys (eg; hardware keys) can coexist.
const MASTER_PUBLIC_KEYS_FILE = "modules/secrets/master.recipients"
const MASTER_PUBLIC_KEYS_HEADER = "# Master public keys. Managed by maintainers/deploy.nu"
# NOTE; Validation patterns with one named capture: parsers return the capture, never their raw input, so only
# validated text flows on.
const HOST_NAME = '^(?<name>[a-z][a-z0-9-]*)$'
const SECRET_NAME = '^(?<name>[A-Za-z0-9_][A-Za-z0-9_-]*)$'
# Reserved: the host key pair is stored under this name, so no secret may use it.
const HOST_KEY_NAME = "host-key"
# The files that the rotate and reset commands replace, as git pathspecs from the top of the repository.
# WARN; Every pattern must match a committed file, or the git stash of print-undo restores nothing.
const SECRET_PATHS = [
    ":/modules/*.recipient*" # master.recipients and host-key.recipient
    ":/modules/*.age"
    ":/modules/*/discovered.json"
]

def shell-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

def make-master-key-help [file: string]: nothing -> string {
    $"make a master private key file with: rage-keygen | rage --passphrase --output ($file | shell-quote)"
}

## Command wrapper
#

# Run a command body in the repository with a private run directory.
def in-repo [
    body: closure # Called as {|run_dir| …}
] {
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
    # NOTE; The repository of the working directory, not of this file: a packaged deploy.nu lives in the nix store.
    let toplevel = ^git rev-parse --show-toplevel | complete
    let repo = $toplevel.stdout | str trim
    if $toplevel.exit_code != 0 or not ($repo | path join maintainers deploy.nu | path exists) {
        error make { msg: "deploy.nu runs inside a checkout of its repository: cd into it first" }
    }
    cd $repo
    let run_dir = ^mktemp --directory $"--tmpdir=($runtime)" deploy-XXXXXX | str trim
    try { do $body $run_dir } finally { rm --recursive --force $run_dir }
}

## Parsing
#

# Extract the validated value from text, or fail with error.
def parse-exactly [
    text: string
    pattern: string # Regex with one named capture
    error: string # The failure message; never holds a secret
]: nothing -> string {
    let matches = $text | parse --regex $pattern
    if ($matches | length) != 1 {
        error make { msg: $error }
    }
    $matches | first | values | first
}

## Hosts
#

def parse-host-name [
    input: string # Host name, like beta for beta.nix
]: nothing -> record {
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
        volume_keys_dir: ($dir | path join "volume-keys")
        host_private_key_file: ($secrets_dir | path join $"($HOST_KEY_NAME).age")
        host_public_key_file: ($secrets_dir | path join $"($HOST_KEY_NAME).recipient")
        discovered_file: ($dir | path join "discovered.json")
    }
}

# Resolve a secret of a host to its encrypted file.
def parse-secret-name [
    h: record # From parse-host-name
    input: string # Secret name; host-key is reserved
]: nothing -> record<name: string, file: string> {
    let rule = $"a secret name of ($h.name) is letters, digits, - and _, does not start with -, and is not ($HOST_KEY_NAME): got '($input)'"
    let name = parse-exactly $input $SECRET_NAME $rule
    if $name == $HOST_KEY_NAME {
        error make { msg: $rule }
    }
    { name: $name, file: ($h.secrets_dir | path join $"($name).age") }
}

def parse-volume-key-name [
    h: record # From parse-host-name
    input: string # Volume key name
]: nothing -> record<name: string, file: string> {
    let name = parse-exactly $input $SECRET_NAME $"a volume key name of ($h.name) is letters, digits, - and _, and does not start with -: got '($input)'"
    { name: $name, file: ($h.volume_keys_dir | path join $"($name).age") }
}

def parse-host-manifest [
    h: record # From parse-host-name
    manifest: record<
        facts: record<deploy: string, encrypted: bool, tpm: bool, sshHostPublicKeys: list<string>, secretPublicKeys: record, services: record>
        secrets: list<record<name: string, rotate: oneof<nothing, string>, generate: oneof<nothing, string>>>
        volumeKeys: list<record<name: string, role: string, generate: string, length: int, installerPath: path>>
        sshHostKeys: list<record<path: path, args: list<string>>>
        stateRoot: string
        preserved: record<directories: list<record<path: string, mode: string>>, files: list<string>>
        binding: oneof<nothing, record<sss: oneof<nothing, record>, unarmed: list<string>, gate: oneof<nothing, record<host: string, url: string>>>>
    > # proesmans.deploy.manifest of the host, as modules/deploy.nix builds it
]: nothing -> record {
    # NOTE; nushell checks the shape at runtime, so a change on the Nix side fails here, before a target is touched.
    # binding.sss (proesmans.encrypt.unlock.binding) stays opaque: it is only forwarded to the target as JSON.
    if $manifest.facts.deploy == "none" {
        error make { msg: $"($h.name) has `deploy = \"none\"`: not a deployable host" }
    }
    let secrets = $manifest.secrets | each {|secret| $secret | merge (parse-secret-name $h $secret.name) }
    let volume_keys = $manifest.volumeKeys | each {|volume_key| $volume_key | merge (parse-volume-key-name $h $volume_key.name) }
    $h | merge $manifest | merge { secrets: $secrets, volumeKeys: $volume_keys }
}

def load-host [
    name: string # Host name, like beta for beta.nix
]: nothing -> record {
    let h = parse-host-name $name
    parse-host-manifest $h (^nix-instantiate --eval --strict --json $h.entrypoint --attr system.config.proesmans.deploy.manifest | from json)
}

def deployable-hosts []: nothing -> list<string> {
    ^nix-instantiate --eval --strict --json --expr "import ./modules/facts/facts.nix { }"
    | from json
    | transpose host facts
    | where {|row| $row.facts.deploy != "none" and ($"($row.host).nix" | path exists) }
    | each {|row| $row.host }
}

def record-discovered [h: record, values: record] {
    let existing = if ($h.discovered_file | path exists) { open $h.discovered_file } else { {} }
    $existing | merge $values | to json --indent 2 | save --force $h.discovered_file
}

def record-secret-public-key [
    h: record
    name: string
    public_key: string
] {
    let recorded = if ($h.discovered_file | path exists) { open $h.discovered_file | get --optional secretPublicKeys } else { null }
    record-discovered $h { secretPublicKeys: ($recorded | default {} | merge { ($name): $public_key }) }
}

## Secrets
#

def read-age-recipients-file [file: path]: nothing -> list<string> {
    open --raw $file | lines | where {|line| $line != "" and not ($line | str starts-with "#") }
}

def age-key-pair [
    private_key: string
    what: string # Name of the key for the user, like "the master private key"
]: nothing -> record<private: string, public: string> {
    let public_key = try { $private_key | ^rage-keygen -y | str trim } catch { error make { msg: $"($what) is not an age private key" } } # -y: derive the public key
    { private: $private_key, public: $public_key }
}

def unlock-master [
    file: path
    --new # A new master private key, not yet one of the master public keys
]: nothing -> record<private: string, public: string> {
    let what = if $new { "new master private key" } else { "master private key" }
    if not ($file | path exists) {
        error make { msg: $"the ($what) file ($file) does not exist", help: (make-master-key-help $file) }
    }
    print $"($what): decrypting ($file)"
    let master_private_key = ^rage --decrypt $file
    let master = age-key-pair $master_private_key $"the ($what)"
    if $new {
        return $master
    }
    let allowed_master_public_keys = read-age-recipients-file $MASTER_PUBLIC_KEYS_FILE
    if $master.public not-in $allowed_master_public_keys {
        error make { msg: $"the public key of this master private key, ($master.public), is not one of the master public keys in ($MASTER_PUBLIC_KEYS_FILE): ($allowed_master_public_keys | str join ', ')" }
    }
    $master
}

def master-private-key-file []: nothing -> path {
    let file = $env.DEPLOY_MASTER_PRIVATE_KEY_FILE?
    if ($file | is-empty) {
        error make { msg: "DEPLOY_MASTER_PRIVATE_KEY_FILE is not set", help: $"export DEPLOY_MASTER_PRIVATE_KEY_FILE=<file>, the passphrase-encrypted master private key file; (make-master-key-help '<file>')" }
    }
    $file
}

def save-host-key-pair [
    dir: path # The host secrets folder, or a staging folder for a replacement
    host_private_key: string # The newest key first; after a rotation the previous key follows
] {
    let encrypted_host_private_key_file = $dir | path join $"($HOST_KEY_NAME).age"
    let host_public_key_file = $dir | path join $"($HOST_KEY_NAME).recipient"
    let host_public_key = $host_private_key | ^rage-keygen -y | collect | lines | first # -y: derive the public key
    $host_private_key | encrypt-to $encrypted_host_private_key_file $MASTER_PUBLIC_KEYS_FILE
    $"($host_public_key)\n" | save --force $host_public_key_file
}

def open-host-private-key [h: record, master: record<private: string, public: string>]: nothing -> string {
    let host_private_key = decrypt-as $h.host_private_key_file $master.private | decode utf-8
    let derived_host_public_key = $host_private_key | ^rage-keygen -y | collect | lines | first # -y: derive the public key
    let recorded_host_public_key = open --raw $h.host_public_key_file | str trim
    if $derived_host_public_key != $recorded_host_public_key {
        error make { msg: $"the host public key of ($h.name), ($h.host_public_key_file), does not match its host private key, ($h.host_private_key_file): the secrets of ($h.name) are encrypted to that public key, so this private key cannot open them" }
    }
    $host_private_key
}

def ensure-host-key-pair [h: record] {
    # NOTE; Making a key pair needs only the master public keys, so the master private key stays locked.
    if ($h.host_private_key_file | path exists) {
        return
    }
    if (glob $"($h.secrets_dir)/*.age" | is-not-empty) {
        error make { msg: $"($h.secrets_dir) has secrets but no host private key ($h.host_private_key_file): restore it with git" }
    }
    if not ($MASTER_PUBLIC_KEYS_FILE | path exists) {
        error make { msg: $"($MASTER_PUBLIC_KEYS_FILE) is missing: run deploy.nu reset-all-secrets to set up the master key pair" }
    }
    save-host-key-pair $h.secrets_dir (^rage-keygen e> /dev/null)
    print $"Made the host key pair of ($h.name): commit ($h.secrets_dir)"
}

# Decrypt a file with a private key.
def decrypt-as [encrypted_file: path, private_key: string]: nothing -> binary {
    # NOTE; Binary, because nushell strips the final newline from command output that it collects as text.
    # WARN; Pass secrets on stdin only: other processes can read arguments and the environment through /proc.
    $private_key | ^rage --decrypt --identity - $encrypted_file | into binary
}

# Encrypt stdin into encrypted_file for every public key in public_keys_file.
def encrypt-to [encrypted_file: path, public_keys_file: path] {
    let plaintext = $in
    mkdir ($encrypted_file | path dirname)
    # NOTE; Written to a partial file and renamed, so an interrupted run never leaves a truncated .age file.
    let partial_file = $"($encrypted_file).tmp"
    try {
        # WARN; Pass secrets on stdin only: other processes can read arguments and the environment through /proc.
        $plaintext | ^rage --encrypt --recipients-file $public_keys_file --output $partial_file
        ^mv --force $partial_file $encrypted_file
    } finally {
        rm --force $partial_file
    }
}

def new-volume-key [volume_key: record]: nothing -> string {
    if $volume_key.generate == "passphrase" {
        random chars --length $volume_key.length
    } else {
        random binary $volume_key.length | encode hex --lower
    }
}

def new-key-pair [
    h: record
    secret: record # A secret of the manifest that sets generate
    run_dir: path # The private run directory: ssh-keygen writes a key pair to files only
]: nothing -> record<private: string, public: string> {
    match $secret.generate {
        "nix-signing-key" => {
            # NOTE; Every key pair needs a name of its own, because Nix finds the key of a signature by its name and
            # trusts only one key per name. A replacement needs the old and the new key trusted at the same time.
            # SEEALSO; modules/personality/builder, how to replace a key pair
            let key_name = $"($h.name)-(date now | format date '%Y%m%d%H%M%S')"
            let private_key = ^nix --extra-experimental-features nix-command key generate-secret --key-name $key_name | str trim
            { private: $private_key, public: ($private_key | ^nix --extra-experimental-features nix-command key convert-secret-to-public | str trim) }
        }
        "ssh-key" => {
            let file = $run_dir | path join $"ssh-key-($secret.name)"
            try {
                ^ssh-keygen -q -t ed25519 -N "" -C $"($h.name)-($secret.name)" -f $file # -N "": no passphrase
                # NOTE; Raw, with its final newline: OpenSSH refuses a private key file without it.
                { private: (open --raw $file), public: (open --raw $"($file).pub" | str trim) }
            } finally {
                rm --force $file $"($file).pub"
            }
        }
        _ => { error make { msg: $"($secret.name) of ($h.name) has generate = '($secret.generate)', which deploy.nu cannot make" } }
    }
}

def generate-secrets [h: record, run_dir: path] {
    for secret in $h.secrets {
        if $secret.generate == null or ($secret.file | path exists) {
            continue
        }
        let key_pair = new-key-pair $h $secret $run_dir
        # NOTE; Public key first: a run that stops in between leaves no .age file, so the next run starts over.
        record-secret-public-key $h $secret.name $key_pair.public
        $key_pair.private | encrypt-to $secret.file $h.host_public_key_file
        print $"Generated ($secret.name) of ($h.name): commit ($h.secrets_dir) and ($h.discovered_file)"
    }
}

# Fail when the files of SECRET_PATHS have uncommitted changes.
def git-guard [] {
    let dirty = ^git status --porcelain -- ...$SECRET_PATHS | str trim --right
    if ($dirty | is-not-empty) {
        error make { msg: $"commit or restore these changes first, because git is the undo of a failed run:\n($dirty)" }
    }
}

# Call after git-guard, right before replacing the first file.
def print-undo [] {
    # NOTE; The user pastes this command into their own shell. Quote the pathspecs, so that git expands the
    # patterns and not the shell: zsh would refuse to run the command, because they match no file.
    print "Replacing the files. To undo this run, also when it stops halfway, use:"
    print $"  git stash push --include-untracked -- ($SECRET_PATHS | each {|path| $path | shell-quote } | str join ' ')"
}

## SSH
#
# A session describes how to reach the target:
#   destination  the ssh destination, exactly as the user gave it
#   ssh_options  the ssh options to reach it
#   as_root      the argv prefix that runs a program of the target system as root
#   bin          where the target system keeps its programs

# Run a command on the target as the login user, with the pipe input as its stdin.
def --wrapped ssh-run [
    session: record
    ...argv: string # The program and its arguments
] {
    # NOTE; Quoted, because ssh joins the words into one string, which the login shell of the target splits again.
    # REF; https://www.rfc-editor.org/rfc/rfc4254#section-6.5
    # NOTE; Keep $in, because without pipe input ssh would drain the stdin of the script.
    $in | run-external "ssh" ...$session.ssh_options $session.destination ...($argv | each {|word| $word | shell-quote })
}

# Run a helper of the target system as root, with the pipe input as its stdin.
def ssh-run-as-root [
    session: record
    helper: string # A program of proesmans.deploy.helpers, which takes its input on stdin
] {
    ssh-run $session ...$session.as_root $"($session.bin)/($helper)"
}

def installer-session [
    installer: string # ssh destination of the booted installer, like nixos@bootstrap.local
    run_dir: path # The run directory, which holds the login key
]: nothing -> record {
    let options = ["-o" "ConnectTimeout=10" "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=no" "-o" "LogLevel=ERROR"]
    let identity = $run_dir | path join "installer-login"
    # WARN; Never hand nixos-anywhere an already installed key, because ssh-copy-id will skip installing that key for
    # the root user.
    ^ssh-keygen -q -t ed25519 -N "" -C "deploy.nu installer login" -f $identity # -N "": no passphrase
    let session = {
        destination: $installer
        # NOTE; BatchMode fails instead of prompting, so a login key that was not authorized surfaces as an error.
        ssh_options: ["-o" "BatchMode=yes" "-o" "IdentitiesOnly=yes" "-i" $identity ...$options]
        # NOTE; Runs programs inside the installed system mounted at /mnt.
        as_root: ["sudo" "--non-interactive" "/run/current-system/sw/bin/nixos-enter" "--root" "/mnt" "--"]
        bin: "/nix/var/nix/profiles/system/sw/bin"
        identity: $identity
    }
    print $"Connecting to ($installer) without checking its host key: the installer makes a new one on every boot"
    print $"Authorizing a login key on ($installer): if asked, type the password you set with passwd on its console"
    # NOTE; ssh-copy-id writes scratch files to $HOME/.ssh, so give it a throwaway HOME. ssh itself ignores HOME and
    # still finds your own keys.
    let copy_home = $run_dir | path join "ssh-copy-id-home"
    mkdir ($copy_home | path join ".ssh")
    with-env { HOME: $copy_home } { ^ssh-copy-id -i $identity ...$options $installer }
    if (ssh-run $session "true" | complete).exit_code != 0 {
        error make { msg: $"ssh to ($installer) failed with the login key that ssh-copy-id authorized" }
    }
    $session
}

def host-session [
    h: record
    login: string # ssh destination of an account that accepts your own keys and has passwordless sudo
    run_dir: path # The run directory, which holds the known_hosts file
]: nothing -> record {
    let keys = $h.facts.sshHostPublicKeys
    if ($keys | is-empty) {
        error make { msg: $"($h.name) has no recorded sshd host keys: install records them" }
    }
    let known_hosts = $run_dir | path join $"($h.name).known_hosts"
    $keys | each {|key| $"($h.name) ($key)\n" } | str join | save --force $known_hosts
    {
        destination: $login
        ssh_options: [
            "-o" "ConnectTimeout=10" "-o" "BatchMode=yes"
            "-o" $"UserKnownHostsFile=($known_hosts)" "-o" "GlobalKnownHostsFile=/dev/null"
            "-o" "StrictHostKeyChecking=yes" "-o" $"HostKeyAlias=($h.name)"
        ]
        as_root: ["sudo" "--non-interactive"]
        bin: "/run/current-system/sw/bin"
    }
}

## Steps on a target
#

# The clevis sss config that binds a host to its unlock gate.
#
# WARN; Keep the advertisement out of the repository, which is public: whoever knows it can make the gate send messages.
def gate-sss [
    h: record
    gate_session: record
]: nothing -> record {
    let advertisement = $h.name | ssh-run-as-root $gate_session unlock-gate-arm | from json
    { t: 1, pins: { tang: [{ url: $h.binding.gate.url, adv: $advertisement }] } }
}

# Record the tang thumbprint of a host in the repository, and bind its keys volume on the host to the tang servers, or to
# its unlock gate.
def update-unlock [
    h: record
    session: record
    opened_master: any # The unlocked master key pair, or null to unlock it on need
    gate_session: any # The session of the unlock gate, or null to leave a host with a gate as it is
] {
    if "tang" in ($h.facts.services | columns) {
        let thumbprint = ssh-run-as-root $session tang-arm | str trim
        record-discovered $h { tangThumbprint: $thumbprint }
        print $"Recorded the tang thumbprint of ($h.name): commit discovered.json, then run deploy.nu update-unlock for the hosts that unlock from it"
    }
    if not $h.facts.encrypted {
        return
    }
    if ($h.binding.unarmed | is-not-empty) {
        print $"No tang thumbprint recorded yet, so left out for ($h.name): ($h.binding.unarmed | str join ', ')"
    }
    if $h.binding.gate != null and $gate_session == null {
        print $"($h.name) keeps the recovery key only, until this binds it to its gate: deploy.nu update-unlock ($h.name) <address of ($h.name)> --gate-target <address of ($h.binding.gate.host)>"
        return
    }
    let sss = if $h.binding.gate == null { $h.binding.sss } else { gate-sss $h $gate_session }
    if $sss == null and ($h.binding.unarmed | is-empty) {
        print $"No other host serves tang to ($h.name), so it keeps the recovery key only"
    } else if $sss == null {
        print $"Too few tang servers have a recorded thumbprint, so ($h.name) keeps the recovery key only. Run update-unlock for them, then for ($h.name)"
    } else {
        # NOTE; The recovery passphrase authorizes the rebind and stays valid.
        let root_volume_key = $h.volumeKeys | where {|volume_key| $volume_key.role == "root" } | first
        if not ($root_volume_key.file | path exists) {
            error make { msg: $"($root_volume_key.file) is missing: ($h.name) runs with a root key that is not in the repository. Restore the file, or reinstall ($h.name) when reset-all-secrets deleted it" }
        }
        let master = if $opened_master == null { unlock-master (master-private-key-file) } else { $opened_master }
        { sss: $sss, key: (decrypt-as $root_volume_key.file $master.private | encode base64) }
            | to json --raw
            | ssh-run-as-root $session deploy-rebind-volumes
        print $"Bound the keys volume of ($h.name) to its tang servers: rerun deploy.nu update-unlock for ($h.name) when they change"
    }
}

def record-hardware [h: record, session: record] {
    # NOTE; A NIC is an ethernet interface with a parent bus (PCI, vmbus, usb; not bridges, tunnels, veth), keyed by
    # name, with the permanent MAC when the driver reports it.
    # WARN; Assumes the installer names NICs like the installed system when both run the same kernel and udev rules.
    let nics = ssh-run $session ip -details -json link
        | from json
        | where {|nic| $nic.link_type == "ether" and ($nic.parentbus? != null) }
        | reduce --fold {} {|nic, found| $found | merge { ($nic.ifname): { mac: ($nic.permaddr? | default $nic.address) } } }
    # NOTE; systemd reports an empty string on bare metal.
    let virtualization = ssh-run $session systemctl show --property Virtualization --value | str trim | default --empty "none"
    record-discovered $h { nics: $nics, virtualization: $virtualization }
}

# Generate an ssh host key below tree and return its public key.
def new-ssh-host-key [
    tree: path # The root the key path is relative to
    key: record # An entry of sshHostKeys in the manifest
]: nothing -> string {
    let file = $tree | path join ($key.path | str trim --left --char "/")
    mkdir ($file | path dirname)
    ^ssh-keygen -q ...$key.args -N "" -f $file # -N "": no passphrase
    ^ssh-keygen -y -f $file | str trim | split row " " | first 2 | str join " " # -y: print the public key of the private key file
}

# Recreate the preserved state of a host at its usual paths below /mnt.
def link-preserved [h: record, session: record] {
    # NOTE; The installed root has none before its first boot. Directories become bind mounts, files symlinks; the
    # reboot drops them.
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

# Build an attribute of the entrypoint of a host and return its store path; the end of its output shows when it fails.
def build-host-attr [
    h: record
    attr: string # Attribute path below the entrypoint, like system.config.system.build.toplevel
]: nothing -> string {
    # NOTE; Too noisy for the terminal, so only the end is shown on failure.
    let result = ^nix-build $h.entrypoint --attr $attr --no-out-link | complete
    if $result.exit_code != 0 {
        print --stderr $"nix-build of ($attr) failed; the end of its output:"
        print --stderr ($result.stderr | lines | last 25 | str join "\n")
        error make { msg: $"building ($attr) of ($h.name) failed" }
    }
    $result.stdout | str trim
}

# Run nixos-anywhere with its output in a log, showing only its step headings; the end of the log shows when it fails.
def --wrapped run-nixos-anywhere [
    log: path # In the run directory
    ...args: string
] {
    # NOTE; Too noisy for the terminal, so only the end is shown on failure. The log lives in the run directory and
    # goes with it.
    # NOTE; Empty stdin: with a terminal there, nixos-anywhere asks ssh for a remote tty, which writes CRLF lines.
    try {
        null | ^nixos-anywhere ...$args o+e>| tee { save --append --raw $log } | lines | each {|line|
            let step = $line | parse --regex '^### (?<step>.*) ###$'
            if ($step | is-not-empty) {
                print $"  nixos-anywhere: ($step.0.step)"
            }
        } | ignore
    } catch {|err|
        print --stderr "nixos-anywhere failed; the end of its output:"
        print --stderr (open --raw $log | lines | last 25 | str join "\n")
        $err | error make { msg: "nixos-anywhere failed" }
    }
}

## Commands
#

# Install a host on a machine booted from the bootstrap ISO.
@example "Provision buddy on the booted bootstrap ISO" "deploy.nu install buddy nixos@bootstrap.local"
def "main install" [
    host: string # Host name, like beta for beta.nix
    installer: string # [user@]host of the booted installer, like nixos@bootstrap.local; an ssh:// URI does not work
] {
    in-repo {|run_dir|
        let h = load-host $host
        print $"[1] Preparing ($h.name) locally: the missing keys, the disko script and the system"
        # NOTE; Also for a host without secrets, so its first secret only needs an update.
        ensure-host-key-pair $h
        let master = unlock-master (master-private-key-file)
        let host_private_key = open-host-private-key $h $master
        generate-secrets $h $run_dir
        # WARN; Never encrypt volume keys to the host key: host root could read the passphrase from the public repo.
        for volume_key in $h.volumeKeys {
            if not ($volume_key.file | path exists) {
                new-volume-key $volume_key | encrypt-to $volume_key.file $MASTER_PUBLIC_KEYS_FILE
                print $"Generated ($volume_key.name) of ($h.name): commit ($volume_key.file)"
            }
        }
        print $"Building ($h.name)"
        let disko = build-host-attr $h system.config.system.build.diskoScript
        let toplevel = build-host-attr $h system.config.system.build.toplevel

        print $"[2] Logging in to the installer ($installer)"
        let installer_session = installer-session $installer $run_dir
        # ERROR; Without collect, lines hides a failed ssh, and a lost connection reads as another system.
        let os_release = ssh-run $installer_session cat /etc/os-release | collect | lines
        if not ($os_release | any {|line| $line =~ '^VARIANT_ID=.*installer' }) {
            error make { msg: $"($installer) is not a NixOS installer: boot the bootstrap ISO" }
        }
        # NOTE; Fail before partitioning wipes the disk, because the host private key is sealed to the TPM.
        # NOTE; find also exits 0 without a match, so only a failed ssh raises an error here.
        if $h.facts.tpm and (ssh-run $installer_session find /dev -maxdepth 1 -name tpmrm0 -type c | str trim | is-empty) {
            error make { msg: $"($installer) has no TPM 2.0 \(/dev/tpmrm0), and the facts of ($h.name) say it has one" }
        }

        print "[3] Partitioning and installing"
        let stage = $run_dir | path join "install"
        # NOTE; The extra-files tree is copied into the installed root, modes kept, before nixos-install runs, so the
        # boot entries already carry this machine-id.
        let tree = $stage | path join "extra-files"
        # NOTE; Host state lives below the state root; link-preserved shows it at the usual paths before nixos-install.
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
            decrypt-as $volume_key.file $master.private | save --raw $plaintext_file
            ["--disk-encryption-keys" $volume_key.installerPath $plaintext_file]
        } | flatten
        let substitute = if $h.facts.deploy == "push" { ["--no-substitute-on-destination"] } else { [] }
        let anywhere_log = $run_dir | path join "nixos-anywhere.log"
        print $"Installing ($h.name) with machine-id ($machine_id)"
        # WARN; Keep kexec in --phases: without it nixos-anywhere logs in as root right away, which has no key on the
        # ISO. On the installer the phase is a no-op.
        try {
            run-nixos-anywhere $anywhere_log --phases kexec,disko -i $installer_session.identity ...$substitute ...$disk_key_args --store-paths $disko $toplevel $installer
            link-preserved $h $installer_session
            run-nixos-anywhere $anywhere_log --phases kexec,install -i $installer_session.identity ...$substitute --extra-files $tree --store-paths $disko $toplevel $installer
        } finally {
            rm --recursive --force $stage
        }

        print $"[4] Finishing ($h.name)"
        try {
            # NOTE; sshd host keys first: every later session verifies them.
            record-discovered $h { sshHostPublicKeys: $sshd_public_keys }
            print $"Recorded the sshd host keys of ($h.name): commit discovered.json"
            $host_private_key | ssh-run-as-root $installer_session deploy-store-host-key
            print $"Stored the host private key on ($h.name)"
            update-unlock $h $installer_session $master null
            record-hardware $h $installer_session
            print $"Recorded the hardware of ($h.name): commit discovered.json"
        } catch {|err|
            $err | error make {
                msg: $"finishing ($h.name) failed"
                help: $"fix the cause, then redo the install: deploy.nu install ($h.name) ($installer)"
            }
        }

        print $"[5] Rebooting into ($h.name)"
        run-nixos-anywhere $anywhere_log --phases kexec,reboot -i $installer_session.identity --store-paths $disko $toplevel $installer
    }
}

# Store the host private key on a host.
#
# Run it after rotate-host-key-pair, and before the update of the host.
@example "Give builder its new host private key" "deploy.nu push-host-key builder builder.local"
def "main push-host-key" [
    host: string # Host name, like beta for beta.nix
    target: string # ssh destination of the host
] {
    in-repo {|run_dir|
        # NOTE; A host installed before the helper existed gets the key using;
        #   1. Update the host. The units that need a secret fail, sshd stays up.
        #   2. Push the key.
        #   3. Update the host again, or reboot it.
        let h = load-host $host
        let session = host-session $h $target $run_dir
        open-host-private-key $h (unlock-master (master-private-key-file)) | ssh-run-as-root $session deploy-store-host-key
        print $"Stored the host private key on ($h.name): update the host to a system with its re-encrypted secrets"
    }
}

# Generate the missing key pairs of a host.
#
# install does this too. Run it for a key pair added to an installed host, or for one whose public key other hosts must
# list first, like a nix store signing key.
@example "Make the nix store signing key of builder" "deploy.nu generate-secrets builder"
def "main generate-secrets" [
    host: string # Host name, like beta for beta.nix
]: nothing -> nothing {
    in-repo {|run_dir|
        let h = load-host $host
        ensure-host-key-pair $h
        generate-secrets $h $run_dir
        print $"Every key pair that ($h.name) declares has its private key in ($h.secrets_dir)"
    }
}

# Record the tang thumbprint of a host in the repository, and bind its keys volume on the host to the tang servers, or to
# its unlock gate.
#
# Run it for the tang servers first, then for the encrypted hosts that unlock from them. For a host with a gate, it waits
# until you approve on Discord.
@example "Bind toot to its tang servers" "deploy.nu update-unlock toot <address of toot>"
@example "Bind buddy to its gate" "deploy.nu update-unlock buddy <address of buddy> --gate-target <address of toot>"
def "main update-unlock" [
    host: string # Host name, like beta for beta.nix
    target: string # ssh destination of the host
    --gate-target: string # ssh destination of the gate of the host
] {
    in-repo {|run_dir|
        let h = load-host $host
        if (not $h.facts.encrypted) and ("tang" not-in ($h.facts.services | columns)) {
            error make { msg: $"($h.name) has no tang fact and is not encrypted: nothing to do" }
        }
        let gate = $h.binding?.gate?
        if ($gate == null) != ($gate_target == null) {
            error make { msg: (if $gate == null { $"($h.name) has no gate: leave out --gate-target" } else { $"($h.name) unlocks through its gate: add --gate-target <address of ($gate.host)>" }) }
        }
        let gate_session = if $gate == null { null } else { host-session (load-host $gate.host) $gate_target $run_dir }
        update-unlock $h (host-session $h $target $run_dir) null $gate_session
    }
}

# Record the hardware of a host in its discovered.json.
@example "Record the facts of the installed builder" "deploy.nu record-hardware builder builder.local"
def "main record-hardware" [
    host: string # Host name, like beta for beta.nix
    target: string # ssh destination of the host
] {
    in-repo {|run_dir|
        let h = load-host $host
        record-hardware $h (host-session $h $target $run_dir)
        print $"Recorded what ($target) reports in ($h.discovered_file): commit it. deploy.nu writes this file, do not edit it by hand"
    }
}

# Create or edit a secret of a host in $EDITOR.
@example "Replace the log webhook URL of builder" "deploy.nu edit-secret builder discord-log-webhook"
def "main edit-secret" [
    host: string # Host name, like beta for beta.nix
    name: string # A secret the host declares in proesmans.secrets
] {
    in-repo {|run_dir|
        let h = load-host $host
        let declared = $h.secrets | where {|secret| $secret.name == $name }
        if ($declared | is-empty) {
            error make { msg: $"($h.name) declares no secret ($name) in proesmans.secrets" }
        }
        let secret = $declared | first
        if $secret.generate != null {
            error make {
                msg: $"($secret.name) of ($h.name) is a key pair that deploy.nu generates: an edited private key would not match its public key"
                help: $"deploy.nu generate-secrets ($h.name) makes it; to replace it, delete ($secret.file) first"
            }
        }
        ensure-host-key-pair $h
        let plaintext_file = $run_dir | path join $secret.name
        if ($secret.file | path exists) {
            let host_private_key = open-host-private-key $h (unlock-master (master-private-key-file))
            decrypt-as $secret.file $host_private_key | save --raw $plaintext_file
        } else {
            touch $plaintext_file
        }
        let checksum_before_edit = open --raw $plaintext_file | hash sha256
        let editor = $env.EDITOR? | default "vi" | split row " " | where {|word| $word != "" }
        print $"Editing a decrypted copy of ($secret.name), deleted when the editor exits; the editor's own swap and backup files are not, keep them off disk. A trailing newline is not part of the value"
        run-external ...$editor $plaintext_file
        # NOTE; Editors append a newline: strip it so it is neither part of the value nor a change.
        let new_value = open --raw $plaintext_file | str replace --regex '\r?\n$' ''
        if ($new_value | hash sha256) == $checksum_before_edit {
            print $"($secret.file) unchanged"
            return
        }
        if ($new_value | is-empty) {
            error make { msg: $"empty secret, ($secret.file) kept" }
        }
        $new_value | encrypt-to $secret.file $h.host_public_key_file
        print $"Wrote ($secret.file): commit it, then update ($h.name)"
    }
}

# Rotate the host key pair of a host.
#
# Generations from before the rotation can still decrypt their secrets, until the next rotation drops the previous key.
@example "Replace the host key pair of builder" "deploy.nu rotate-host-key-pair builder"
def "main rotate-host-key-pair" [
    host: string # Host name, like beta for beta.nix
] {
    in-repo {|run_dir|
        git-guard
        let h = parse-host-name $host
        if not ($h.host_private_key_file | path exists) {
            error make { msg: $"($h.name) has no host key pair yet: generate-secrets, edit-secret or install makes it" }
        }
        let old_host_private_key = open-host-private-key $h (unlock-master (master-private-key-file))
        let previous_key = $old_host_private_key | lines | where {|line| $line | str starts-with "AGE-SECRET-KEY-" } | first
        let new_host_private_key = [(^rage-keygen e> /dev/null) $previous_key] | str join "\n"
        let staged_secrets_dir = $run_dir | path join "rotate"
        mkdir $staged_secrets_dir
        save-host-key-pair $staged_secrets_dir $new_host_private_key
        let new_host_public_key_file = $staged_secrets_dir | path join $"($HOST_KEY_NAME).recipient"
        for encrypted_file in (glob $"($h.secrets_dir)/*.age") {
            let file_name = $encrypted_file | path basename
            if $file_name != $"($HOST_KEY_NAME).age" {
                decrypt-as $encrypted_file $old_host_private_key | encrypt-to ($staged_secrets_dir | path join $file_name) $new_host_public_key_file
            }
        }
        print-undo
        for staged_file in (ls $staged_secrets_dir) {
            ^mv --force $staged_file.name $h.secrets_dir
        }
        print $"Replaced the host key pair of ($h.name): commit ($h.secrets_dir), run deploy.nu push-host-key ($h.name) <target>, then update the host. The old host private key still opens older copies of these files in git history"
    }
}

# Rotate the master key pair.
#
# Give the new master key pair as either a passphrase-encrypted private key file,
# or as a recipients file of new master public keys, so the new private keys never reach this machine.
@example "Swap the master key pair" "deploy.nu rotate-master-key-pair --new-master-private-key-file ~/master-key.age"
@example "Swap to master public keys held elsewhere" "deploy.nu rotate-master-key-pair --new-master-public-keys ~/master.recipients"
def "main rotate-master-key-pair" [
    --new-master-private-key-file: path # The new master private key, passphrase-encrypted
    --new-master-public-keys: path # Recipients file of the new master public keys
]: nothing -> nothing {
    if ($new_master_private_key_file == null) == ($new_master_public_keys == null) {
        error make {
            msg: "give exactly one of --new-master-private-key-file and --new-master-public-keys"
            help: (make-master-key-help "<file>")
        }
    }
    # Expand before the run changes to the repository root.
    let new_master_private_key_file = if $new_master_private_key_file == null { null } else { $new_master_private_key_file | path expand }
    let new_master_public_keys_file = if $new_master_public_keys == null { null } else { $new_master_public_keys | path expand }
    in-repo {|run_dir|
        git-guard
        # NOTE; The new key is checked before the old one is unlocked, so a wrong new passphrase costs one prompt.
        let new_master_public_keys = if $new_master_private_key_file != null {
            [(unlock-master --new $new_master_private_key_file).public]
        } else {
            let listed_public_keys = read-age-recipients-file $new_master_public_keys_file
            if ($listed_public_keys | is-empty) or (("" | ^rage --encrypt --recipients-file $new_master_public_keys_file --output /dev/null | complete).exit_code != 0) {
                error make { msg: $"($new_master_public_keys_file) holds no valid age public keys" }
            }
            $listed_public_keys
        }
        let old_master = unlock-master (master-private-key-file)
        let old_master_public_keys = read-age-recipients-file $MASTER_PUBLIC_KEYS_FILE
        if ($new_master_public_keys | sort) == ($old_master_public_keys | sort) {
            error make { msg: "the new master public keys are the current ones" }
        }
        let staged_master_public_keys_file = $run_dir | path join "master.recipients"
        let master_public_keys_file_contents = [$MASTER_PUBLIC_KEYS_HEADER ...$new_master_public_keys] | str join "\n" | $"($in)\n"
        $master_public_keys_file_contents | save --force $staged_master_public_keys_file
        print-undo
        let encrypted_files = (glob $"modules/personality/*/secrets/($HOST_KEY_NAME).age") ++ (glob "modules/personality/*/volume-keys/*.age")
        for encrypted_file in $encrypted_files {
            decrypt-as $encrypted_file $old_master.private | encrypt-to $encrypted_file $staged_master_public_keys_file
        }
        $master_public_keys_file_contents | save --force $MASTER_PUBLIC_KEYS_FILE
        print $"Master public keys are now ($new_master_public_keys | str join ', '): commit ($MASTER_PUBLIC_KEYS_FILE), modules/personality/*/secrets and modules/personality/*/volume-keys. The old master private key and the git history still open the old host private keys and the volume keys: use reset-all-secrets when it leaked."
        if $new_master_private_key_file != null {
            print $"Unlock with the new master private key from now on: export DEPLOY_MASTER_PRIVATE_KEY_FILE=($new_master_private_key_file | shell-quote)"
        }
    }
}

# Start all secrets over, for the first setup or when the master private key leaked or is lost.
#
# Every installed host needs a reinstall afterwards, because this deletes every secret and volume key. It makes new key
# pairs, and lists the values to enter with edit-secret.
@example "Create the secrets, or start them over" "deploy.nu reset-all-secrets ~/master-key.age"
def "main reset-all-secrets" [
    new_master_private_key_file: path # The new master private key, passphrase-encrypted
]: nothing -> nothing {
    # Expand before the run changes to the repository root.
    let new_master_private_key_file = $new_master_private_key_file | path expand
    in-repo {|run_dir|
        git-guard
        let new_master = unlock-master --new $new_master_private_key_file
        if ($MASTER_PUBLIC_KEYS_FILE | path exists) and (read-age-recipients-file $MASTER_PUBLIC_KEYS_FILE) == [$new_master.public] {
            error make { msg: "the new master private key is the current one" }
        }
        print "Evaluating every deployable host"
        let hosts = deployable-hosts | each {|name| load-host $name }

        print-undo
        [$MASTER_PUBLIC_KEYS_HEADER $new_master.public] | str join "\n" | $"($in)\n" | save --force $MASTER_PUBLIC_KEYS_FILE
        # NOTE; Leave the new volume keys to install, because the disks of a host open with the old ones until then.
        for deleted_dir in (glob "modules/personality/*/{secrets,volume-keys}") {
            rm --recursive --force $deleted_dir
        }
        for h in $hosts {
            ensure-host-key-pair $h
            if ($h.facts.secretPublicKeys | is-not-empty) {
                record-discovered $h { secretPublicKeys: {} }
            }
            generate-secrets $h $run_dir
        }

        print $"Master public key is now ($new_master.public): commit ($MASTER_PUBLIC_KEYS_FILE), modules/personality/*/secrets, modules/personality/*/volume-keys and modules/personality/*/discovered.json"
        print $"Unlock with the new master private key from now on: export DEPLOY_MASTER_PRIVATE_KEY_FILE=($new_master_private_key_file | shell-quote)"
        for h in $hosts {
            for secret in ($h.secrets | where {|secret| $secret.generate == null }) {
                print $"Enter a new value \(($secret.rotate)) with:\n  deploy.nu edit-secret ($h.name) ($secret.name)"
            }
        }
        # NOTE; Only install records sshd host keys, so a host that has them is installed.
        let deployed = $hosts | where {|h| $h.facts.sshHostPublicKeys | is-not-empty } | get name
        if ($deployed | is-not-empty) {
            print $"Installed with the old secrets and volume keys, reinstall them: ($deployed | str join ', ')"
        }
    }
}
