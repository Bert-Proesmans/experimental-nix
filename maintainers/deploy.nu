#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#coreutils nixpkgs#findutils nixpkgs#gnugrep nixpkgs#gnused nixpkgs#nix nixpkgs#nixos-anywhere nixpkgs#openssh nixpkgs#rage nixpkgs#git --command nu --no-config-file

# NOTE; deploy.nu never commits: review and commit what it writes, so git stays both the record and the undo.
#
# Secrets use three layers of age keys (age calls a public key a recipient, a private key an identity):
#   master key pair  only the operator holds the private key; the public keys are modules/secrets/master.recipients
#   host key pair    one per host; the private key is stored encrypted to the master public keys in
#                    modules/personality/<host>/secrets/host-key.age, the public key in host-key.recipient next to it
#   host secrets     modules/personality/<host>/secrets/<name>.age, readable with the host private key only; deploy.nu
#                    generates the ones a host declares with generate, a key pair with its public key in discovered.json
#                    (secretPublicKeys)
# The middle layer keeps rotating the master cheap: the host secrets stay as they are.
#
# The system of a host carries its secrets in encrypted form, and the host decrypts them at boot with its host private
# key. install stores that key on the host, so a changed secret needs no other step than an update of the host.
# SEEALSO; modules/secrets
#
# The volume keys of a host, modules/personality/<host>/volume-keys/<name>.age, are encrypted to the master public keys.
# WARN; Never encrypt them to the host public key: the repository is public and the running host holds its private key,
# so root on the host could read its recovery passphrase.
#
# WARN; Plaintext secrets must never reach a place other processes or a disk can see:
#   - never in the environment or an argument list, which other processes can read through /proc;
#   - at most in a nushell variable, never exported, handed to programs on stdin like;
#     $host_private_key | rage --decrypt --identity - file.age | consumer
#   - as a file only when a program insists on a path (the nixos-anywhere inputs, the editor buffer, the key pairs of
#     ssh-keygen): inside the private run directory on the tmpfs, deleted as soon as that program is done.

# Provision hosts and manage the secrets of this repository. Run it inside a checkout of the repository.
#
# Environment:
#   DEPLOY_MASTER_PRIVATE_KEY_FILE  the master private key, passphrase-encrypted; required to open host private keys and
#                                   volume keys
#   XDG_RUNTIME_DIR                 required; a tmpfs, so plaintext never reaches a disk
#   EDITOR                          the editor of edit-secret, default vi
def main [] {
    help main
}

## Constants
#

# NOTE; The master public keys live in a committed file of their own, in the age recipients format: one key per line, so
# several master keys (eg; hardware keys) can coexist. rage encrypts the host private keys and the volume keys to that
# file directly (--recipients-file), deploy.nu refuses a master private key it does not list, and making a host key pair
# needs only this file, never the master private key.
const MASTER_PUBLIC_KEYS_FILE = "modules/secrets/master.recipients"
const MASTER_PUBLIC_KEYS_HEADER = "# Managed by maintainers/deploy.nu: the master public keys. The host private keys (modules/personality/*/secrets/host-key.age) and the volume keys (modules/personality/*/volume-keys/*.age) are encrypted to exactly these."
# NOTE; Validation patterns with one named capture: parsers return the capture, never their raw input, so only
# validated text flows on.
const HOST_NAME = '^(?<name>[a-z][a-z0-9-]*)$'
const SECRET_NAME = '^(?<name>[A-Za-z0-9_][A-Za-z0-9_-]*)$'
const STATE_PATH = '^(?<path>/[A-Za-z0-9._@+/-]*)$'
const FILE_MODE = '^(?<mode>[0-7]{3,4})$'
# Reserved: the host key pair is stored under this name, so no secret may use it.
const HOST_KEY_NAME = "host-key"
# The kinds of generate that make a key pair.
# SEEALSO; modules/secrets, keyPairKinds
const KEY_PAIR_KINDS = ["nix-signing-key" "age-key" "ssh-key"]

# Quote text for the shell of the user, so a printed command with a path of spaces or quotes can be pasted as is.
def shell-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

# The commands that make a passphrase-encrypted master private key file.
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
    let toplevel = do { ^git rev-parse --show-toplevel } | complete
    let repo = $toplevel.stdout | str trim
    if $toplevel.exit_code != 0 or not ($repo | path join maintainers deploy.nu | path exists) {
        error make { msg: "deploy.nu runs inside a checkout of its repository: cd into it first" }
    }
    cd $repo
    let dir = ^mktemp --directory $"--tmpdir=($runtime)" deploy-XXXXXX | str trim
    try { do $body $dir } finally { rm --recursive --force $dir }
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

# Resolve a host name to its paths.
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
        dir: $dir
        secrets_dir: $secrets_dir
        volume_keys_dir: ($dir | path join "volume-keys")
        host_private_key_file: ($secrets_dir | path join $"($HOST_KEY_NAME).age")
        host_public_key_file: ($secrets_dir | path join $"($HOST_KEY_NAME).recipient")
        discovered_file: ($dir | path join "discovered.json")
    }
}

# Resolve a secret name of a host to its encrypted file.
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

# Resolve a volume key name of a host to its encrypted file.
def parse-volume-key-name [
    h: record # From parse-host-name
    input: string # Volume key name
]: nothing -> record<name: string, file: string> {
    let name = parse-exactly $input $SECRET_NAME $"a volume key name of ($h.name) is letters, digits, - and _, and does not start with -: got '($input)'"
    { name: $name, file: ($h.volume_keys_dir | path join $"($name).age") }
}

# Merge the deploy manifest into a deployable host.
def parse-host-manifest [
    h: record # From parse-host-name
    manifest: record<
        facts: record<deploy: string, encrypted: bool, tpm: bool, sshHostPublicKeys: list<string>, services: record>
        secrets: list<record<name: string, rotate: oneof<nothing, string>, generate: oneof<nothing, string>, length: oneof<nothing, int>>>
        volumeKeys: list<record<name: string, role: string, generate: string, length: int, installerPath: path>>
        sshHostKeys: list<record<path: path, args: list<string>>>
        stateRoot: string
        hostKeyFile: string
        preserved: record<directories: list<record<path: string, mode: string>>, files: list<string>>
        binding: oneof<nothing, record<sss: oneof<nothing, record>, unarmed: list<string>>>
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

# Load a deployable host.
def load-host [
    name: string # Host name, like beta for beta.nix
]: nothing -> record {
    let h = parse-host-name $name
    parse-host-manifest $h (^nix-instantiate --eval --strict --json $h.entrypoint --attr system.config.proesmans.deploy.manifest | from json)
}

# List the deployable hosts.
def deployable-hosts []: nothing -> list<string> {
    ^nix-instantiate --eval --strict --json --expr "import ./modules/facts/facts.nix { }"
    | from json
    | transpose host facts
    | where {|row| $row.facts.deploy != "none" and ($"($row.host).nix" | path exists) }
    | each {|row| $row.host }
}

# Merge values into the discovered.json of a host.
def record-discovered [h: record, values: record] {
    let existing = if ($h.discovered_file | path exists) { open $h.discovered_file } else { {} }
    $existing | merge $values | to json --indent 2 | save --force $h.discovered_file
}

# Record the public keys of generated key pairs, by secret name, in the discovered.json of a host.
def record-secret-public-keys [
    h: record
    public_keys: record
    --replace # Replace the recorded ones instead of adding to them
] {
    let recorded = if $replace { {} } else { recorded-secret-public-keys $h }
    record-discovered $h { secretPublicKeys: ($recorded | merge $public_keys) }
}

# The public keys of generated key pairs that the discovered.json of a host records, by secret name.
def recorded-secret-public-keys [h: record]: nothing -> record {
    if ($h.discovered_file | path exists) {
        open $h.discovered_file | get --optional secretPublicKeys | default {}
    } else {
        {}
    }
}

## Secrets
#

# List the public keys of an age recipients file.
def read-age-recipients-file [file: path]: nothing -> list<string> {
    open --raw $file | lines | where {|line| $line != "" and not ($line | str starts-with "#") }
}

# Derive the key pair of an age private key.
def age-key-pair [
    private_key: string
    what: string # Name of the key for the user, like "the master private key"
]: nothing -> record<private: string, public: string> {
    let public_key = try { $private_key | ^rage-keygen -y | str trim } catch { error make { msg: $"($what) is not an age private key" } } # -y: derive the public key
    { private: $private_key, public: $public_key }
}

# Unlock a master key pair from its passphrase-encrypted file.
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

# The master private key file, from DEPLOY_MASTER_PRIVATE_KEY_FILE.
def master-private-key-file []: nothing -> path {
    let file = $env.DEPLOY_MASTER_PRIVATE_KEY_FILE?
    if ($file | is-empty) {
        error make { msg: "DEPLOY_MASTER_PRIVATE_KEY_FILE is not set", help: $"export DEPLOY_MASTER_PRIVATE_KEY_FILE=<file>, the passphrase-encrypted master private key file; (make-master-key-help '<file>')" }
    }
    $file
}

# Save a host key pair into dir.
def save-host-key-pair [
    dir: path # The host secrets folder, or a staging folder for a replacement
    host_private_key: string # The newest key first, see rotate-host-key-pair
    master_public_keys_file: path
] {
    let encrypted_host_private_key_file = $dir | path join $"($HOST_KEY_NAME).age"
    let host_public_key_file = $dir | path join $"($HOST_KEY_NAME).recipient"
    let host_public_key = $host_private_key | ^rage-keygen -y | collect | lines | first # -y: derive the public key
    $host_private_key | encrypt-to $encrypted_host_private_key_file $master_public_keys_file
    $"($host_public_key)\n" | save --force $host_public_key_file
}

# Decrypt the host private key of a host.
def open-host-private-key [h: record, master: record<private: string, public: string>]: nothing -> string {
    let host_private_key = decrypt-as $h.host_private_key_file $master.private | decode utf-8
    let derived_host_public_key = $host_private_key | ^rage-keygen -y | collect | lines | first # -y: derive the public key
    let recorded_host_public_key = open --raw $h.host_public_key_file | str trim
    if $derived_host_public_key != $recorded_host_public_key {
        error make { msg: $"the host public key of ($h.name), ($h.host_public_key_file), does not match its host private key, ($h.host_private_key_file): the secrets of ($h.name) are encrypted to that public key, so this private key cannot open them" }
    }
    $host_private_key
}

# Make the host key pair of a host on first use.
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
    save-host-key-pair $h.secrets_dir (^rage-keygen e> /dev/null) $MASTER_PUBLIC_KEYS_FILE
    print $"Made the host key pair of ($h.name): commit ($h.secrets_dir)"
}

# Decrypt a file with a private key.
def decrypt-as [encrypted_file: path, private_key: string]: nothing -> binary {
    # NOTE; As binary: nushell strips the final newline of program output it collects as text, and an OpenSSH private
    # key needs it.
    $private_key | ^rage --decrypt --identity - $encrypted_file | into binary
}

# Encrypt stdin into encrypted_file for every public key in public_keys_file.
def encrypt-to [encrypted_file: path, public_keys_file: path] {
    let plaintext = $in
    mkdir ($encrypted_file | path dirname)
    # NOTE; Written to a partial file and renamed, so an interrupted run never leaves a truncated .age file.
    let partial_file = $"($encrypted_file).tmp"
    try {
        $plaintext | ^rage --encrypt --recipients-file $public_keys_file --output $partial_file
        ^mv --force $partial_file $encrypted_file
    } finally {
        rm --force $partial_file
    }
}

# Generate the value of a secret or volume key of a host in the kind it declares; public is the public key of a key
# pair, null for the other kinds.
def new-secret-material [
    h: record
    entry: record # A secret or volume key of the manifest, whose generate names the kind
    run_dir: path # The private run directory: ssh-keygen writes a key pair to files only
]: nothing -> record<private: string, public: oneof<nothing, string>> {
    # NOTE; Without a length nushell picks one of its own. The assertion of modules/secrets does not reach deploy.nu,
    # which evaluates only the manifest.
    if $entry.generate in ["passphrase" "hex"] and $entry.length == null {
        error make { msg: $"($entry.name) of ($h.name) has generate = '($entry.generate)' without a length" }
    }
    match $entry.generate {
        "passphrase" => { private: (random chars --length $entry.length), public: null }
        "hex" => { private: (random binary $entry.length | encode hex --lower), public: null }
        "nix-signing-key" => {
            # NOTE; Nix finds the key of a signature by its name, so a new key pair gets a new name: the day it was made.
            let key_name = $"($h.name)-(date now | format date '%Y%m%d')"
            let private_key = ^nix --extra-experimental-features nix-command key generate-secret --key-name $key_name | str trim
            { private: $private_key, public: ($private_key | ^nix --extra-experimental-features nix-command key convert-secret-to-public | str trim) }
        }
        "age-key" => {
            let private_key = ^rage-keygen e> /dev/null
            { private: $private_key, public: ($private_key | ^rage-keygen -y | str trim) } # -y: derive the public key
        }
        "ssh-key" => {
            let file = $run_dir | path join $"ssh-key-($entry.name)"
            try {
                ^ssh-keygen -q -t ed25519 -N "" -C $"($h.name)-($entry.name)" -f $file # -N "": no passphrase
                # NOTE; Raw, with its final newline: OpenSSH refuses a private key file without it.
                { private: (open --raw $file), public: (open --raw $"($file).pub" | str trim) }
            } finally {
                rm --force $file $"($file).pub"
            }
        }
        _ => { error make { msg: $"($entry.name) of ($h.name) has generate = '($entry.generate)', which deploy.nu cannot make" } }
    }
}

# List the secrets a host generates and has no value of yet.
def ungenerated-secrets [h: record]: nothing -> table {
    $h.secrets | where {|secret| $secret.generate != null and not ($secret.file | path exists) }
}

# Generate the ungenerated secrets of a host into its secrets folder; return their names.
def generate-secrets [h: record, run_dir: path]: nothing -> list<string> {
    # NOTE; collect: each is lazy, so a caller that looks at the first name only would generate only that one.
    ungenerated-secrets $h | each {|secret|
        let material = new-secret-material $h $secret $run_dir
        # NOTE; The public key first: a run that stops in between leaves no .age file, so the next run generates anew.
        if $material.public != null {
            record-secret-public-keys $h { ($secret.name): $material.public }
        }
        $material.private | encrypt-to $secret.file $h.host_public_key_file
        print $"Generated ($secret.name) of ($h.name): commit ($h.secrets_dir) and ($h.discovered_file)"
        $secret.name
    } | collect
}

# Fail when the master public keys, the host secrets, the volume keys or the discovered facts have uncommitted changes.
def git-guard [] {
    let dirty = ^git status --porcelain -- $MASTER_PUBLIC_KEYS_FILE ':(glob)modules/personality/*/secrets/**' ':(glob)modules/personality/*/volume-keys/**' ':(glob)modules/personality/*/discovered.json' | str trim
    if ($dirty | is-not-empty) {
        error make { msg: "commit or restore the changes to modules/secrets/master.recipients, modules/personality/*/secrets, modules/personality/*/volume-keys and modules/personality/*/discovered.json first: git is the undo of a failed run" }
    }
}

## SSH
#
# NOTE; An ssh client cannot pass an argument list: it joins the words into one string, and the remote login shell
# splits it again (`$SHELL -c <string>`).
#
# REF; RFC 4254 section 6.5 (the "exec" request), sshd(8) LOGIN PROCESS
#
# WARN; So every word sent must survive that round trip unchanged: only words written in this file, preserved paths and
# modes (link-preserved), the path of the host private key (hostKeyFile of the manifest), and base64. Anything else
# travels on stdin or as base64. Options are written here and no operand starts with -, except the - for stdin, so the
# remote program never mistakes an operand for an option.
#
# A session describes how to reach the target:
#   ssh      the `ssh … <login>` argv
#   as_root  the argv prefix that runs a program of the target system as root
#   bin      where the target system keeps its programs

# Run a command on the target as the login user, with the pipeline input as its stdin.
def --wrapped ssh-run [
    session: record
    ...argv: string # Only words that survive the remote shell unchanged, see the SSH section
] {
    run-external ...$session.ssh ...$argv
}

# Run a program of the target system as root, with the pipeline input as its stdin.
def ssh-run-as-root [
    session: record
    program: string # A program of proesmans.deploy.helpers or of the system
    ...operands: string # Only words that survive the remote shell unchanged, see the SSH section
] {
    run-external ...$session.ssh ...$session.as_root $"($session.bin)/($program)" ...$operands
}

# Run a check on the target and return its result, failing only when ssh itself fails.
def --wrapped ssh-probe [
    session: record
    ...argv: string # A check whose exit code is the answer, other than 255
]: nothing -> record {
    let result = do { ssh-run $session ...$argv } | complete
    if $result.exit_code == 255 {
        error make { msg: $"ssh failed: ($result.stderr | str trim)" }
    }
    $result
}

# Open a session on the installer.
def installer-session [
    installer: string # ssh destination of the booted installer, like nixos@bootstrap.local
    dir: path # The run directory, which holds the login key
]: nothing -> record {
    let options = ["-o" "ConnectTimeout=10" "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=no" "-o" "LogLevel=ERROR"]
    let identity = $dir | path join "installer-login"
    # WARN; Never hand nixos-anywhere a key of yours: the bootstrap ISO already trusts it via
    # /etc/ssh/authorized_keys.d, so its ssh-copy-id writes nothing to ~/.ssh/authorized_keys, and its
    # `cp ~/.ssh/authorized_keys /root/.ssh || true` leaves root without a key. A fresh key always gets written.
    ^ssh-keygen -q -t ed25519 -N "" -C "deploy.nu installer login" -f $identity # -N "": no passphrase
    let session = {
        # NOTE; BatchMode fails instead of prompting, so a login key that was not authorized surfaces as an error.
        ssh: ["ssh" "-o" "BatchMode=yes" "-o" "IdentitiesOnly=yes" "-i" $identity ...$options $installer]
        # NOTE; Runs programs inside the installed system mounted at /mnt.
        as_root: ["sudo" "--non-interactive" "/run/current-system/sw/bin/nixos-enter" "--root" "/mnt" "--"]
        bin: "/nix/var/nix/profiles/system/sw/bin"
        identity: $identity
    }
    print $"Connecting to ($installer) without checking its host key: the installer makes a new one on every boot"
    print $"Authorizing a login key on ($installer): without a key of yours it accepts, type the password you set for the account \(passwd on the installer console). It is asked only once: nixos-anywhere reuses this key"
    # WARN; The ssh-copy-id script needs ~/.ssh for scratch files, so it runs with HOME in the run directory. ssh reads
    # ~/.ssh from the password database, not HOME, so your own keys still log in.
    let copy_home = $dir | path join "ssh-copy-id-home"
    mkdir ($copy_home | path join ".ssh")
    with-env { HOME: $copy_home } { ^ssh-copy-id -i $identity ...$options $installer }
    if (do { ssh-run $session "true" } | complete).exit_code != 0 {
        error make { msg: $"ssh to ($installer) failed with the login key that ssh-copy-id authorized" }
    }
    $session
}

# Open a session on the running host.
def host-session [
    h: record
    login: string # ssh destination of an account that accepts your own keys and has passwordless sudo
    dir: path # The run directory, which holds the known_hosts file
]: nothing -> record {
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

# Open a session on the target of a command.
def target-session [
    h: record
    target: string # ssh destination of the running host, or of the installer when installer is set
    installer: bool
    dir: path
]: nothing -> record {
    if $installer {
        installer-session $target $dir
    } else {
        host-session $h $target $dir
    }
}

## Steps on a target
#

# Store the host private key in the installed root at /mnt, sealed to the TPM when the host has one.
def store-host-key [h: record, session: record, host_private_key: string] {
    let file = $"/mnt($h.hostKeyFile)"
    ssh-run $session sudo --non-interactive install --directory --mode 0700 ($file | path dirname)
    if $h.facts.tpm {
        # NOTE; To the TPM alone. The host key of systemd-creds (--with-key=host+tpm2) would lie on the same disk as the
        # sealed key, and is bound to the machine-id, which is another one on the installer.
        # WARN; A systemd older than the one of the installer cannot open it: build the ISO and the host from one
        # lon.lock.
        $host_private_key | ssh-run $session sudo --non-interactive systemd-creds encrypt --with-key=tpm2 $"--name=($HOST_KEY_NAME)" - $file
        ssh-run $session sudo --non-interactive chmod 0400 $file
    } else {
        $host_private_key | ssh-run $session sudo --non-interactive install --mode 0400 /dev/stdin $file
    }
}

# Write the unlock metadata of a host.
def update-unlock [
    h: record
    session: record
    opened_master: any # The master key pair when the caller already unlocked it, or null to unlock it on need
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
    if $h.binding.sss == null {
        print $"Fewer tang servers than the unlock threshold have a recorded thumbprint: the volumes of ($h.name) keep the recovery key only. Run deploy.nu update-unlock for its tang servers, then for ($h.name)"
    } else {
        # NOTE; The recovery passphrase authorizes the rebind and stays valid. sss is JSON, so it travels as base64.
        let root_volume_key = $h.volumeKeys | where {|volume_key| $volume_key.role == "root" } | first
        if not ($root_volume_key.file | path exists) {
            error make { msg: $"($root_volume_key.file) is missing: ($h.name) runs with a root key that is not in the repository, restore the file" }
        }
        let master = if $opened_master == null { unlock-master (master-private-key-file) } else { $opened_master }
        let encoded_sss = $h.binding.sss | to json --raw | encode base64
        decrypt-as $root_volume_key.file $master.private | ssh-run-as-root $session deploy-rebind-volumes $encoded_sss
        print $"Bound the keys volume of ($h.name) to its tang servers: rerun deploy.nu update-unlock for ($h.name) when they change"
    }
}

# Record the hardware of a host in its discovered.json.
def record-hardware [h: record, session: record] {
    # NOTE; A NIC is an ethernet interface with a parent bus (PCI, vmbus, usb; not bridges, tunnels, veth), keyed by
    # name, with the permanent MAC when the driver reports it.
    # WARN; Assumes the installer names NICs like the installed system when both run the same kernel and udev rules.
    let nics = ssh-run $session ip -details -json link
        | from json
        | where {|nic| $nic.link_type == "ether" and ($nic.parentbus? != null) }
        | reduce --fold {} {|nic, found| $found | merge { ($nic.ifname): { mac: ($nic.permaddr? | default $nic.address) } } }
    # NOTE; Exits 1 with "none" on bare metal, which is a valid answer.
    let virtualization = ssh-probe $session systemd-detect-virt | get stdout | str trim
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

# Validate a path of the preserved state of a host, which link-preserved sends over ssh.
def parse-state-path [
    input: string # An absolute path from the deploy manifest
]: nothing -> string {
    parse-exactly $input $STATE_PATH $"a preserved path is absolute, of letters, digits and ._@+/-: got '($input)'"
}

# Recreate the preserved state of a host at its usual paths below /mnt.
def link-preserved [h: record, session: record] {
    # NOTE; The installed root has none before its first boot. Directories become bind mounts, files symlinks; the
    # reboot drops them.
    let state_root = parse-state-path $h.stateRoot
    for directory in $h.preserved.directories {
        let path = parse-state-path $directory.path
        let mode = parse-exactly $directory.mode $FILE_MODE $"a preserved directory mode is octal, like 0755: got '($directory.mode)'"
        let source = $"/mnt($state_root)($path)"
        let target = $"/mnt($path)"
        ssh-run $session sudo --non-interactive install --directory --mode $mode $source $target
        ssh-run $session sudo --non-interactive mount --bind $source $target
    }
    for file in $h.preserved.files {
        let path = parse-state-path $file
        let target = $"/mnt($path)"
        ssh-run $session sudo --non-interactive mkdir --parents ($target | path dirname)
        ssh-run $session sudo --non-interactive ln --symbolic --force --no-dereference $"($state_root)($path)" $target
    }
}

# Build an attribute of the entrypoint of a host and return its store path; the end of its output shows when it fails.
def build-host-attr [
    h: record
    attr: string # Attribute path below the entrypoint, like system.config.system.build.toplevel
]: nothing -> string {
    # NOTE; nix-build reports every derivation it builds and every path it fetches: on the terminal they bury the steps
    # of deploy.nu.
    let result = do { ^nix-build $h.entrypoint --attr $attr --no-out-link } | complete
    if $result.exit_code != 0 {
        print --stderr $"nix-build of ($attr) failed; the end of its output:"
        print --stderr ($result.stderr | lines | last 40 | str join "\n")
        error make { msg: $"building ($attr) of ($h.name) failed" }
    }
    $result.stdout | str trim
}

# Run nixos-anywhere with its output in a log, showing only its step headings; the end of the log shows when it fails.
def --wrapped run-nixos-anywhere [
    log: path # In the run directory
    ...args: string
] {
    # NOTE; disko traces every command (set -x, hardcoded upstream) and the install lists every store path it copies:
    # on the terminal they bury the steps of deploy.nu. The log lives in the run directory and goes with it.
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
        print --stderr (open --raw $log | lines | last 40 | str join "\n")
        $err | error make { msg: "nixos-anywhere failed" }
    }
}

## Commands
#

# Install a host on a machine booted from the bootstrap ISO.
@example "Provision beta on the booted bootstrap ISO" "deploy.nu install beta nixos@bootstrap.local"
def "main install" [
    host: string # Host name, like beta for beta.nix
    installer: string # ssh destination of the booted installer, like nixos@bootstrap.local
] {
    in-repo {|tmpdir|
        let h = load-host $host
        print $"[1] Preparing ($h.name) locally: the missing keys, the disko script and the system"
        # NOTE; Every host gets its host private key, also one without secrets: its first secret then needs an update
        # only.
        ensure-host-key-pair $h
        let master = unlock-master (master-private-key-file)
        let host_private_key = open-host-private-key $h $master
        generate-secrets $h $tmpdir | ignore
        for volume_key in $h.volumeKeys {
            if not ($volume_key.file | path exists) {
                (new-secret-material $h $volume_key $tmpdir).private | encrypt-to $volume_key.file $MASTER_PUBLIC_KEYS_FILE
                print $"Generated ($volume_key.name) of ($h.name): commit ($volume_key.file)"
            }
        }
        print $"Building ($h.name)"
        let disko = build-host-attr $h system.config.system.build.diskoScript
        let toplevel = build-host-attr $h system.config.system.build.toplevel

        print $"[2] Logging in to the installer ($installer)"
        let installer_session = installer-session $installer $tmpdir
        let os_release = ssh-run $installer_session cat /etc/os-release | lines
        if not ($os_release | any {|line| $line =~ '^VARIANT_ID=.*installer' }) {
            error make { msg: $"($installer) is not a NixOS installer: boot the bootstrap ISO" }
        }
        # NOTE; The host private key is sealed to the TPM; fail now, before partitioning wipes the disk.
        if $h.facts.tpm and (ssh-probe $installer_session test -c /dev/tpmrm0).exit_code != 0 {
            error make { msg: $"($installer) has no TPM 2.0 \(/dev/tpmrm0), and the facts of ($h.name) say it has one" }
        }

        print "[3] Partitioning: the plaintext inputs stay in the private run directory until nixos-anywhere is done"
        let stage = $tmpdir | path join "install"
        # NOTE; This tree holds the sshd host keys. nixos-anywhere copies it into the installed root in its install phase.
        let tree = $stage | path join "extra-files"
        # NOTE; Host state lives below the state root; link-preserved shows it at the usual paths before nixos-install.
        let state_root = $h.stateRoot | str trim --left --char "/"
        let state_tree = $tree | path join $state_root
        mkdir $state_tree
        let sshd_public_keys = $h.sshHostKeys | each {|ssh_host_key| new-ssh-host-key $state_tree $ssh_host_key }
        ^find $tree -type d -exec chmod 0755 "{}" +
        let disk_keys_dir = $stage | path join "disk-keys"
        mkdir $disk_keys_dir
        let disk_key_args = $h.volumeKeys | each {|volume_key|
            let plaintext_file = $disk_keys_dir | path join $volume_key.name
            decrypt-as $volume_key.file $master.private | save --raw $plaintext_file
            ["--disk-encryption-keys" $volume_key.installerPath $plaintext_file]
        } | flatten
        let substitute = if $h.facts.deploy == "push" { ["--no-substitute-on-destination"] } else { [] }
        let anywhere_log = $tmpdir | path join "nixos-anywhere.log"
        # WARN; Keep kexec in --phases: without it nixos-anywhere logs in as root right away, which has no key on the
        # ISO. On the installer the phase is a no-op.
        try {
            run-nixos-anywhere $anywhere_log --phases kexec,disko -i $installer_session.identity ...$substitute ...$disk_key_args --store-paths $disko $toplevel $installer
            link-preserved $h $installer_session
            # NOTE; deploy.nu generates the machine-id here because nixos-install writes it into the boot entries.
            let machine_id = random uuid | str replace --all "-" ""
            let machine_id_file = "/mnt" | path join $state_root "etc" "machine-id"
            $"($machine_id)\n" | ssh-run $installer_session sudo --non-interactive install -D --mode 0444 /dev/stdin $machine_id_file

            # NOTE; After link-preserved, which mounts the directory of the key from the state root.
            print $"[4] Storing the host private key of ($h.name) in the installed root at /mnt"
            store-host-key $h $installer_session $host_private_key

            print $"[5] Installing ($h.name) with machine-id ($machine_id)"
            run-nixos-anywhere $anywhere_log --phases kexec,install -i $installer_session.identity ...$substitute --extra-files $tree --store-paths $disko $toplevel $installer
        } finally {
            rm --recursive --force $stage
        }

        print $"[6] Finishing ($h.name) in the installed system mounted at /mnt: sshd host keys, unlock, hardware"
        try {
            # NOTE; sshd host keys first: every later session verifies them.
            record-discovered $h { sshHostPublicKeys: $sshd_public_keys }
            print $"Recorded the sshd host keys of ($h.name): commit discovered.json"
            update-unlock $h $installer_session $master
            record-hardware $h $installer_session
            print $"Recorded the hardware of ($h.name): commit discovered.json"
        } catch {|err|
            $err | error make {
                msg: $"finishing ($h.name) failed; the installed system stays mounted at /mnt on ($installer)"
                help: $"retry the failed step with deploy.nu update-unlock or record-hardware ($h.name) ($installer) --installer, then reboot the installer by hand"
            }
        }

        print $"[7] Rebooting into ($h.name)"
        run-nixos-anywhere $anywhere_log --phases kexec,reboot -i $installer_session.identity --store-paths $disko $toplevel $installer
    }
}

# Store the host private key of a host, after rotate-host-key-pair.
#
# Run it before the update to a system whose secrets are encrypted to the new host key pair.
@example "Give builder its new host private key" "deploy.nu push-host-key builder builder.local"
def "main push-host-key" [
    host: string # Host name, like beta for beta.nix
    target: string # ssh destination of the running host
] {
    in-repo {|tmpdir|
        let h = load-host $host
        let session = host-session $h $target $tmpdir
        open-host-private-key $h (unlock-master (master-private-key-file)) | ssh-run-as-root $session deploy-store-host-key
        print $"Stored the host private key on ($h.name): update the host to a system with its re-encrypted secrets"
    }
}

# Generate the secrets a host declares with generate and has no value of yet.
#
# install generates them too. On its own it adds one to an installed host, or makes a key pair whose public key other
# hosts must list before the host uses it, like a nix store signing key.
@example "Make the nix store signing key of builder" "deploy.nu generate-secrets builder"
def "main generate-secrets" [
    host: string # Host name, like beta for beta.nix
]: nothing -> nothing {
    in-repo {|tmpdir|
        let h = load-host $host
        # NOTE; Generating needs only the host public key: the master private key stays locked.
        if (ungenerated-secrets $h | is-not-empty) {
            ensure-host-key-pair $h
        }
        if (generate-secrets $h $tmpdir | is-empty) {
            print $"($h.name) has a value for every secret it generates"
        }
    }
}

# Write the unlock metadata of a host.
#
# Run it for the tang servers first, then for the encrypted hosts that unlock from them.
@example "Bind beta to its tang servers" "deploy.nu update-unlock beta beta.local"
def "main update-unlock" [
    host: string # Host name, like beta for beta.nix
    target: string # ssh destination of the host, or of the installer with --installer
    --installer # The target is the installer
] {
    in-repo {|tmpdir|
        let h = load-host $host
        if (not $h.facts.encrypted) and ("tang" not-in ($h.facts.services | columns)) {
            error make { msg: $"($h.name) has no tang fact and is not encrypted: it has no unlock metadata" }
        }
        update-unlock $h (target-session $h $target $installer $tmpdir) null
    }
}

# Record the hardware of a host in its discovered.json.
@example "Record the facts of the installed builder" "deploy.nu record-hardware builder builder.local"
def "main record-hardware" [
    host: string # Host name, like beta for beta.nix
    target: string # ssh destination of the host, or of the installer with --installer
    --installer # The target is the installer
] {
    in-repo {|tmpdir|
        let h = load-host $host
        record-hardware $h (target-session $h $target $installer $tmpdir)
        print $"Recorded what ($target) reports in ($h.discovered_file): commit it. deploy.nu writes this file, do not edit it by hand"
    }
}

# Create or edit a secret of a host in $EDITOR.
@example "Replace the log webhook URL of builder" "deploy.nu edit-secret builder discord-log-webhook"
def "main edit-secret" [
    host: string # Host name, like beta for beta.nix
    name: string # A secret the host declares in proesmans.secrets
] {
    in-repo {|tmpdir|
        let h = load-host $host
        let secret = parse-secret-name $h $name
        if ($h.secrets | any {|declared| $declared.name == $secret.name and $declared.generate in $KEY_PAIR_KINDS }) {
            error make {
                msg: $"($secret.name) of ($h.name) is a key pair that deploy.nu generates: an edited private key would not match its public key"
                help: $"deploy.nu generate-secrets ($h.name) makes it; to replace it, delete ($secret.file) first"
            }
        }
        ensure-host-key-pair $h
        let plaintext_file = $tmpdir | path join $secret.name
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
# The host private key file keeps the previous key behind the new one, so the host still boots the generations from
# before the rotation. The next rotation drops it.
@example "Replace the host key pair of builder" "deploy.nu rotate-host-key-pair builder"
def "main rotate-host-key-pair" [
    host: string # Host name, like beta for beta.nix
] {
    in-repo {|tmpdir|
        git-guard
        let h = parse-host-name $host
        if not ($h.host_private_key_file | path exists) {
            error make { msg: $"($h.name) has no host key pair yet: generate-secrets, edit-secret or install makes it" }
        }
        let old_host_private_key = open-host-private-key $h (unlock-master (master-private-key-file))
        let previous_key = $old_host_private_key | lines | where {|line| $line | str starts-with "AGE-SECRET-KEY-" } | first
        let new_host_private_key = [(^rage-keygen e> /dev/null) $previous_key] | str join "\n"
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
    in-repo {|tmpdir|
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
        let staged_master_public_keys_file = $tmpdir | path join "master.recipients"
        let master_public_keys_file_contents = [$MASTER_PUBLIC_KEYS_HEADER ...$new_master_public_keys] | str join "\n" | $"($in)\n"
        $master_public_keys_file_contents | save --force $staged_master_public_keys_file
        try {
            let encrypted_files = (glob $"modules/personality/*/secrets/($HOST_KEY_NAME).age") ++ (glob "modules/personality/*/volume-keys/*.age")
            for encrypted_file in $encrypted_files {
                decrypt-as $encrypted_file $old_master.private | encrypt-to $encrypted_file $staged_master_public_keys_file
            }
            $master_public_keys_file_contents | save --force $MASTER_PUBLIC_KEYS_FILE
        } catch {|err|
            $err | error make {
                msg: "re-encrypting the host private keys and the volume keys failed halfway"
                help: $"undo the run with git restore ($MASTER_PUBLIC_KEYS_FILE) modules/personality"
            }
        }
        print $"Master public keys are now ($new_master_public_keys | str join ', '): commit ($MASTER_PUBLIC_KEYS_FILE), modules/personality/*/secrets and modules/personality/*/volume-keys. The old master private key and the git history still open the old host private keys and the volume keys: use reset-all-secrets when it leaked."
        if $new_master_private_key_file != null {
            print $"Unlock with the new master private key from now on: export DEPLOY_MASTER_PRIVATE_KEY_FILE=($new_master_private_key_file | shell-quote)"
        }
    }
}

# Start all secrets over, for the first setup or when the master private key leaked or is lost.
#
# The new master private key is read from a passphrase-encrypted file.
@example "Create the secrets, or start them over" "deploy.nu reset-all-secrets ~/master-key.age"
def "main reset-all-secrets" [
    new_master_private_key_file: path # The new master private key, passphrase-encrypted
]: nothing -> nothing {
    # Expand before the run changes to the repository root.
    let new_master_private_key_file = $new_master_private_key_file | path expand
    in-repo {|tmpdir|
        git-guard
        print "Starting all secrets over: the master key pair, and the host key pair, secrets and volume keys of every deployable host. Nothing is replaced before every answer is in; then the files no deployable host names are deleted"
        let new_master = unlock-master --new $new_master_private_key_file
        let old_master = if not ($MASTER_PUBLIC_KEYS_FILE | path exists) {
            null
        } else {
            # NOTE; The key file can be unset, lost, or already the new one: offer to go on without it.
            try { unlock-master (master-private-key-file) } catch {|err|
                print --stderr $"the current master private key does not open: ($err.msg)"
                if (input "continue as if it is lost? [y/N] " | str trim | str lowercase) not-in ["y" "yes"] {
                    error make { msg: "aborted: the current master private key does not open" }
                }
                null
            }
        }
        if $old_master != null and $old_master.public == $new_master.public {
            error make { msg: "the new master private key is the current one" }
        }
        let stage = $tmpdir | path join "reset"
        mkdir $stage
        let staged_master_public_keys_file = $stage | path join "master.recipients"
        [$MASTER_PUBLIC_KEYS_HEADER $new_master.public] | str join "\n" | $"($in)\n" | save --force $staged_master_public_keys_file
        let hosts = deployable-hosts | each {|name| load-host $name }
        mut unset_secrets = []
        mut staged_public_keys = []
        for h in $hosts {
            let staged_secrets_dir = $stage | path join $h.name "secrets"
            mkdir $staged_secrets_dir
            save-host-key-pair $staged_secrets_dir (^rage-keygen e> /dev/null) $staged_master_public_keys_file
            let new_host_public_key_file = $staged_secrets_dir | path join $"($HOST_KEY_NAME).recipient"
            let old_host_private_key = if $old_master != null and ($h.host_private_key_file | path exists) {
                open-host-private-key $h $old_master
            } else {
                null
            }
            mut host_public_keys = {}
            for declared_secret in $h.secrets {
                if $declared_secret.generate != null {
                    let material = new-secret-material $h $declared_secret $tmpdir
                    $material.private | encrypt-to ($staged_secrets_dir | path join $"($declared_secret.name).age") $new_host_public_key_file
                    if $material.public != null {
                        $host_public_keys = $host_public_keys | insert $declared_secret.name $material.public
                    }
                    continue
                }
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
                (new-secret-material $h $volume_key $tmpdir).private | encrypt-to ($stage | path join $h.name "volume-keys" $"($volume_key.name).age") $staged_master_public_keys_file
            }
            $staged_public_keys = $staged_public_keys | append { h: $h, public_keys: $host_public_keys }
        }

        # Everything is answered: replace.
        try {
            for replaced_dir in (glob "modules/personality/*/{secrets,volume-keys}") {
                rm --recursive --force $replaced_dir
            }
            for h in $hosts {
                for staged_dir in (ls ($stage | path join $h.name)) {
                    ^mv $staged_dir.name $h.dir
                }
            }
            ^mv --force $staged_master_public_keys_file $MASTER_PUBLIC_KEYS_FILE
            for staged in $staged_public_keys {
                if ($staged.public_keys | is-not-empty) or ($staged.h.facts.secretPublicKeys | is-not-empty) {
                    record-secret-public-keys --replace $staged.h $staged.public_keys
                }
            }
        } catch {|err|
            $err | error make {
                msg: "replacing the secrets failed halfway"
                help: $"undo the run with git restore and git clean on ($MASTER_PUBLIC_KEYS_FILE), modules/personality/*/secrets, modules/personality/*/volume-keys and modules/personality/*/discovered.json"
            }
        }

        print $"Master public key is now ($new_master.public): commit ($MASTER_PUBLIC_KEYS_FILE), modules/personality/*/secrets, modules/personality/*/volume-keys and modules/personality/*/discovered.json"
        print $"Unlock with the new master private key from now on: export DEPLOY_MASTER_PRIVATE_KEY_FILE=($new_master_private_key_file | shell-quote)"
        if ($unset_secrets | is-not-empty) {
            print $"Not set, add them with deploy.nu edit-secret <host> <name>: ($unset_secrets | str join ', ')"
        }
        # NOTE; install records the sshd host keys: a host with them was installed.
        let deployed = $hosts | where {|h| $h.facts.sshHostPublicKeys | is-not-empty } | get name
        if ($deployed | is-not-empty) {
            print $"Installed with the old secrets and volume keys, reinstall them: ($deployed | str join ', ')"
        }
    }
}
