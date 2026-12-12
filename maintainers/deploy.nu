#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#bash nixpkgs#coreutils nixpkgs#diffutils nixpkgs#findutils nixpkgs#gnugrep nixpkgs#gnused nixpkgs#util-linux nixpkgs#nix nixpkgs#nixos-anywhere nixpkgs#openssh nixpkgs#rage nixpkgs#git --command nu --no-config-file

# deploy.nu: provision hosts and manage the secrets of this repository. Works on the repository root (parent of
# maintainers/); commits nothing: review and commit what it writes.
#
# Secrets are age files encrypted to modules/secrets/master.recipients only; hosts get them as systemd credentials.
# A secret never enters an environment variable, an argument list or a nushell value: it lives in an unlinked file on the
# tmpfs $env.XDG_RUNTIME_DIR and in pipes between programs, so it never reaches a disk.
#
# Environment:
#   DEPLOY_MASTER_KEY_FILE  passphrase-encrypted age identity file of the master key, made with
#                           `rage-keygen | rage --passphrase -o <file>`; without it the master key is asked for
#   XDG_RUNTIME_DIR         must be set and be a tmpfs
#   EDITOR                  the editor of edit-secret, default vi
def main [] {
    help main
}

# ============================================================ bridge: secrets as handles
# Nushell passes records of locators and commands, never a secret; bash (CORE) decrypts and owns the tmpfs.
# Linux only: a re-openable file is /proc/<pid>/fd/<n>.

const CORE = r#'
# secret-core: the only place plaintext secrets are handled outside the programs that need them.
# Usage: bash -c "$CORE" secret-core <verb> ...   (verbs: hold, pipe, store)
# Source spec, shared by all verbs:  [OPTS] -- PRODUCER... --end REST...
#   producer = argv printing the plaintext (stdin /dev/null), or empty + --prompt for a hidden tty prompt
#   OPTS     = --prompt TEXT | --match ERE | --keep-newline | --optional
set -euo pipefail
umask 077
die() { echo "secret: $*" >&2; exit 1; }

parse() { # splits "$@" into opts / prod / rest
    opts=(); prod=(); rest=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do opts+=("$1"); shift; done
    [ $# -gt 0 ] && shift
    while [ $# -gt 0 ] && [ "$1" != --end ]; do prod+=("$1"); shift; done
    [ $# -gt 0 ] && shift
    rest=("$@")
}

# materialize: run the producer (or prompt) into an unlinked tmpfs file held open on $fd; the plaintext is never in a bash
# variable.
materialize() {
    local prompt= match= strip=1 optional= dir f p tty_state
    set -- "${opts[@]}"
    while [ $# -gt 0 ]; do case $1 in
        --prompt) prompt=$2; shift 2 ;;
        --match) match=$2; shift 2 ;;
        --keep-newline) strip=; shift ;;
        --optional) optional=1; shift ;;
        *) die "unknown option $1" ;;
    esac; done
    dir=${XDG_RUNTIME_DIR:-}
    [ -n "$dir" ] || die "XDG_RUNTIME_DIR is not set"
    [ "$(stat --file-system --format %T "$dir")" = tmpfs ] || die "$dir is not a tmpfs, the secret would reach a disk"
    f=$(mktemp -p "$dir" secret-XXXXXX)   # forks before any secret exists
    exec {fd}<>"$f"
    rm -- "$f"                             # unlinked: only the fd reaches the plaintext
    p=/proc/self/fd/$fd
    filter() { if [ -n "$match" ]; then
        grep -vE '^[[:space:]]*(#|$)' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'; else cat; fi; }
    if [ -n "$prompt" ]; then
        { : </dev/tty; } 2>/dev/null || die "no terminal to prompt on"
        tty_state=$(stty -g </dev/tty)
        trap 'stty "$tty_state" </dev/tty' EXIT
        printf '%s' "$prompt" >/dev/tty
        stty -echo </dev/tty
        head -n 1 </dev/tty | filter >&"$fd" || true
        stty "$tty_state" </dev/tty; trap - EXIT; echo >/dev/tty
    else
        "${prod[@]}" </dev/null | filter >&"$fd" || die "the producer of the secret failed"
    fi
    # a trailing newline (added by head, editors) is not part of the value
    if [ -n "$strip" ] && [ -s "$p" ] && tail -c 1 "$p" | cmp -s - <(printf '\n'); then truncate --size=-1 "$p"; fi
    if [ ! -s "$p" ]; then
        [ -n "$optional" ] && { EMPTY=1; return 0; }
        die "empty secret"
    fi
    if [ -n "$match" ]; then   # never print the content on mismatch
        [ "$(grep -c '' "$p")" = 1 ] && grep -qE "$match" "$p" || die "the secret is not in the expected format"
    fi
}

verb=${1:?verb}; shift
EMPTY=
case $verb in
hold)  # hold NUPID SOURCE: keep the file open in a tiny process that dies with nu; print its re-openable path
    nupid=$1; shift; parse "$@"; materialize
    if [ -n "$EMPTY" ]; then echo; exit 0; fi
    tail --pid="$nupid" -f /dev/null </dev/null >/dev/null 2>&1 &
    echo "/proc/$!/fd/$fd" ;;
pipe)  # pipe SOURCE REST: run REST with the secret on stdin; the fd is closed for REST
    parse "$@"; materialize
    exec "${rest[@]}" < /proc/self/fd/$fd {fd}>&- ;;
store)  # store TO RECIPIENTS REPLACE SOURCE: secret -> rage for the recipients file -> temp file next to TO -> TO
    to=$1 recipients=$2 replace=$3; shift 3; parse "$@"
    if [ "$replace" != 1 ] && [ -e "$to" ]; then die "$to exists"; fi
    materialize                      # a failed or aborted prompt/producer leaves nothing next to $to
    mkdir -p "$(dirname "$to")"; tmp=$(mktemp "$to.XXXXXX"); trap 'rm -f "$tmp"' EXIT
    rage --encrypt -R "$recipients" < /proc/self/fd/$fd {fd}>&- > "$tmp"
    if [ "$replace" = 1 ]; then mv -f -- "$tmp" "$to"; else ln -- "$tmp" "$to"; fi ;;
*) die "unknown verb $verb" ;;
esac
'#

# bash -c <core> <verb> ...: stdio is inherited, so a secret-consuming command streams as usual.
def --wrapped core [verb: string, ...args: string] {
    ^bash -c $CORE secret-core $verb ...$args
}

# Source spec of a handle for the core: [OPTS] -- PRODUCER... --end
def source-spec [handle: record, opts: list<string>]: nothing -> list<string> {
    [...$handle.opts ...$opts "--" ...$handle.argv "--end"]
}

def match-opt [pattern: any]: nothing -> list<string> {
    if $pattern == null { [] } else { ["--match" $pattern] }
}

# A value that a command prints, like [rage --decrypt file]. --match: ERE; comment and blank lines are dropped and exactly
# one remaining line must match.
def "secret from-cmd" [argv: list<string>, --match: string]: nothing -> record {
    { kind: cmd, argv: $argv, opts: (match-opt $match) }
}

# A value in an age file. Without an identity, rage asks for a passphrase on the terminal.
def "secret from-age" [file: string, --identity: record]: nothing -> record {
    secret from-cmd [rage --decrypt ...(if $identity == null { [] } else { ["-i" $identity.path] }) $file]
}

# The operator's answer to a hidden prompt, asked on every use. --optional: Enter means none (hold gives null).
def "secret prompt" [text: string, --optional]: nothing -> record {
    { kind: prompt, argv: [], opts: ["--prompt" $text ...(if $optional { ["--optional"] } else { [] })] }
}

# Random values, made anew on every use: hold the handle to use one value twice.
def "secret random chars" [length: int]: nothing -> record {
    secret from-cmd [bash -c 'LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c "$1"' random ($length | into string)]
}

def "secret random hex" [bytes: int]: nothing -> record {
    secret from-cmd [bash -c 'head -c "$1" /dev/urandom | od -An -vtx1 | tr -d " \n"' random ($bytes | into string)]
}

# Produce or ask now, keep the plaintext in an unlinked tmpfs file, return a handle whose `path` re-opens it. The holder
# process ends with `secret release` or when nu exits. Null: --optional and nothing entered.
def "secret hold" [handle: record, --match: string, --optional]: nothing -> any {
    let opts = [...(match-opt $match) ...(if $optional { ["--optional"] } else { [] })]
    let path = core hold ($nu.pid | into string) ...(source-spec $handle $opts) | str trim
    if $path == "" {
        return null
    }
    { kind: held, path: $path, pid: ($path | split row "/" | get 2 | into int), argv: [cat $path], opts: [] }
}

def "secret release" [held: any] {
    if $held != null {
        ^kill $held.pid
    }
}

# Hold the handles while the closure runs; it gets the list of paths. A handle that is held already passes through.
def with-secrets [handles: list<record>, body: closure] {
    let held = $handles | each {|h| if $h.kind == held { $h } else { secret hold $h } }
    try { do $body ($held | get path) } finally {
        $held | zip $handles | each {|pair| if $pair.1.kind != held { secret release $pair.0 } } | ignore
    }
}

# Run a command with the secret as its stdin; the file is closed for the command.
def --wrapped "secret pipe-into" [handle: record, ...command: string] {
    core pipe ...(source-spec $handle []) ...$command
}

# Encrypt the secret to the recipients file into <file> (via a temp file next to it). Refuses an existing file unless
# --replace, which swaps it atomically. Leaves nothing behind on failure.
def "secret store" [handle: record, file: string, --recipients: string = "modules/secrets/master.recipients", --replace] {
    core store $file $recipients (if $replace { "1" } else { "0" }) ...(source-spec $handle [])
}

def "secret recipient" [identity: record]: nothing -> string {
    secret pipe-into $identity rage-keygen -y | str trim
}

# ============================================================ repository queries

const SECRET_NAME = '^[A-Za-z0-9_-]+$'
const SECRET_FILE = '^modules/personality/[a-z][a-z0-9-]*/secrets/[A-Za-z0-9_-]+\.age$'
const PUBLIC_KEY = '^[a-z0-9@.-]+ [A-Za-z0-9+/]+=*$'
const MASTER_RECIPIENTS = "modules/secrets/master.recipients"
const RECIPIENTS_HEADER = "# Managed by maintainers/deploy.nu: every secret of the repository is encrypted to exactly these recipients."

def nix-eval [expression: string]: nothing -> any {
    ^nix-instantiate --eval --strict --json --expr $expression | from json
}

# Facts of a host, as validated by modules/hosts/schema.nix (derived values like fqdn included).
def host-facts [host: string]: nothing -> record {
    nix-eval (["(import ./modules/hosts/facts.nix { })." $host] | str join)
}

# Every host that deploy.nu deploys: an entrypoint <host>.nix at the repository root, and a `deploy` fact other than none.
def deployable-hosts []: nothing -> list<string> {
    nix-eval "builtins.mapAttrs (_: host: host.deploy) (import ./modules/hosts/facts.nix { })"
    | transpose "host" "deploy"
    | where {|row| $row.deploy != "none" and ($"($row.host).nix" | path exists) }
    | get host
}

def host-config [host: string, attr: string]: nothing -> any {
    nix-eval (["(import ./" $host ".nix { }).system.config." $attr] | str join)
}

# The unit whose activity means that the booted host is healthy: health.target of the health gate when the host enables
# proesmans.health (modules/health), else multi-user.target.
def health-unit [host: string]: nothing -> string {
    if (host-config $host "proesmans.health.enable or false") { "health.target" } else { "multi-user.target" }
}

# Rejects entries with a malformed file path or no rotate hint, whatever host names them.
def check-secrets [secrets: table]: nothing -> table {
    for secret in $secrets {
        if not ($secret.file =~ $SECRET_FILE) {
            error make { msg: $"($secret.host) names ($secret.file): a secret file is modules/personality/<host>/secrets/<name>.age" }
        }
        if $secret.rotate == null {
            error make { msg: $"($secret.host) reads ($secret.name) from ($secret.file) without saying where to rotate it: set its rotate" }
        }
    }
    $secrets
}

# The external secrets the host reads (proesmans.secrets); file is relative to the repository root.
def host-secrets [host: string]: nothing -> table<name: string, rotate: string, file: string> {
    let expression = (["map (s: { inherit (s) name rotate; file = toString s.file; }) (builtins.attrValues (import ./" $host ".nix { }).system.config.proesmans.secrets)"] | str join)
    let secrets = nix-eval $expression | update file { path relative-to $env.PWD } | insert host $host
    check-secrets $secrets | reject host
}

# host-secrets of every deployable host in one evaluation, plus the host that reads each.
def all-secrets []: nothing -> table<host: string, name: string, rotate: string, file: string> {
    let hosts = deployable-hosts | each {|host| $'"($host)"' } | str join " "
    let expression = 'builtins.concatMap (host: map (s: { inherit host; inherit (s) name rotate; file = toString s.file; }) (builtins.attrValues (import (./. + "/${host}.nix") { }).system.config.proesmans.secrets)) [ HOSTS ]' | str replace "HOSTS" $hosts
    check-secrets (nix-eval $expression | update file { path relative-to $env.PWD })
}

# proesmans.unlock.volumeKeys of an encrypted host; unencrypted hosts have none and are not evaluated.
def volume-keys [host: string]: nothing -> list<record> {
    if (host-facts $host).encrypted { host-config $host "proesmans.unlock.volumeKeys" } else { [] }
}

def ssh-host-keys [host: string]: nothing -> list<record> {
    host-config $host "services.openssh.hostKeys"
}

def initrd-host-keys [host: string]: nothing -> list<record> {
    host-config $host "proesmans.unlock.initrdSshHostKeys"
}

# proesmans.unlock.binding of an encrypted host: devices, sss (clevis config or null) and unarmed peers (no thumbprint yet).
def binding [host: string]: nothing -> record {
    host-config $host "proesmans.unlock.binding"
}

# ============================================================ ssh

# Where programs of the installed system run: in the chroot of the mounted installer, or on the running host.
const IN_INSTALLER = {
    prefix: ["sudo" "--non-interactive" "/run/current-system/sw/bin/nixos-enter" "--root" "/mnt" "--"]
    bin: "/nix/var/nix/profiles/system/sw/bin"
}
const ON_HOST = {
    prefix: ["sudo" "--non-interactive"]
    bin: "/run/current-system/sw/bin"
}
const ENTRIES_DIR = "/mnt/boot/loader/entries"

# Single-quote a value for the shell on the other side: ssh joins its arguments into one command line.
def sh-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

# The installer logs in as nixos.
def target-kind [target: string]: nothing -> string {
    if ($target | str starts-with "nixos@") { "installer" } else { "host" }
}

# What `remote` needs: ssh target and options, and where helpers run. Installer host keys change on every boot, so they are
# not pinned; an installed host is reached as deploy-user, only with the host keys recorded at its install.
def make-session [host: string, target: string, kind: string, dir: string]: nothing -> record {
    let base = ["-o" "ConnectTimeout=10"]
    if $kind == "installer" {
        return {
            target: $target
            opts: [...$base "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=no"]
            place: $IN_INSTALLER
            env: {}
        }
    }
    let login = if ($target | str contains "@") { $target } else { $"deploy-user@($target)" }
    if ($login | split row "@" | first) != "deploy-user" {
        error make { msg: $"($host) is reached as deploy-user after the install: use deploy-user@<address>" }
    }
    let keys = (host-facts $host).sshHostPublicKeys
    if ($keys | is-empty) {
        error make { msg: $"($host) has no recorded sshd host keys: record the host keys first \(install records them)" }
    }
    let known_hosts = $dir | path join "known_hosts"
    $keys | each {|key| $"($host) ($key)" } | str join "\n" | $"($in)\n" | save --force $known_hosts
    {
        target: $login
        opts: [
            ...$base
            "-o" $"UserKnownHostsFile=($known_hosts)"
            "-o" "GlobalKnownHostsFile=/dev/null"
            "-o" "StrictHostKeyChecking=yes"
            "-o" $"HostKeyAlias=($host)"
        ]
        place: $ON_HOST
        env: {}
    }
}

# Log in once. Key first; the installer falls back to a password prompt, held until the command exits and fed to ssh by an
# askpass shim (the session env says how), so every later call logs in with it.
# GOTCHA; never pass a login key (-i, IdentityFile) to nixos-anywhere: it uploads a generated key to the installer and copies
# that file to root, and with a login key ssh-copy-id thinks the key is authorized already.
def open-ssh-session [host: string, target: string, kind: string, dir: string]: nothing -> record {
    let session = make-session $host $target $kind $dir
    let probe = $session | update opts {|s| [...$s.opts "-o" "BatchMode=yes"] }
    if (succeeds $probe "true") {
        return $session
    }
    if $kind != "installer" {
        error make { msg: $"ssh to ($session.target) failed: deploy-user logs in with a key only" }
    }
    let password = secret hold (secret prompt $"ssh password of ($target): ")
    let shim = $dir | path join "askpass"
    "#!/bin/sh\ncase \"$1\" in *assword*) exec cat -- \"$DEPLOY_ASKPASS_FILE\" ;; *) exit 1 ;; esac\n" | save --force $shim
    ^chmod 0700 $shim
    let askpass = { SSH_ASKPASS: $shim, SSH_ASKPASS_REQUIRE: "force", DEPLOY_ASKPASS_FILE: $password.path }
    load-env $askpass
    if not (succeeds $session "true") {
        error make { msg: $"ssh to ($session.target) failed with the key and with that password" }
    }
    $session | update env $askpass
}

def --wrapped remote-argv [session: record, ...command: string]: nothing -> list<string> {
    ["ssh" ...$session.opts $session.target ...($command | each {|word| $word | sh-quote })]
}

# Run a command on the target; the pipeline input is its stdin.
def --wrapped remote [session: record, ...command: string] {
    run-external ...(remote-argv $session ...$command)
}

# Whether a command succeeds on the target. A failing command and a failing ssh look the same.
def --wrapped succeeds [session: record, ...command: string]: nothing -> bool {
    let argv = remote-argv $session ...$command
    (do { run-external ...$argv } | complete).exit_code == 0
}

def helper-argv [session: record, name: string]: nothing -> list<string> {
    [...$session.place.prefix $"($session.place.bin)/($name)"]
}

# nixos-anywhere; the password of open-ssh-session reaches it through the environment.
def --wrapped anywhere [...arguments: string] {
    ^nixos-anywhere ...$arguments
}

# ============================================================ operations

def validate-host [host: string] {
    # The host name ends up in a file name, a nix expression and a regex.
    if not ($host =~ '^[a-z][a-z0-9-]*$') {
        error make { msg: $"host must be a plain name like beta, got '($host)'" }
    }
    if not ($"($host).nix" | path exists) {
        error make { msg: $"($host).nix is not a host entrypoint of this repository" }
    }
    if (host-facts $host).deploy == "none" {
        error make { msg: $"($host) has `deploy = \"none\"`: not a deployable host" }
    }
}

# Merge values into discovered.json of the host; each step owns its keys.
def record-discovered [host: string, values: record] {
    let file = $"modules/personality/($host)/discovered.json"
    let existing = if ($file | path exists) { open $file } else { {} }
    $existing | merge $values | to json --indent 2 | save --force $file
}

# Ethernet interfaces with a parent bus (PCI, vmbus, usb; so no bridges, tunnels, veth) from `ip -details -json link`:
# MAC by interface name, the permanent one when the driver reports it.
def nics-from-ip []: string -> record {
    from json
    | where {|nic| $nic.link_type == "ether" and ($nic.parentbus? != null) }
    | reduce --fold {} {|nic, found| $found | merge { ($nic.ifname): { mac: ($nic.permaddr? | default $nic.address) } } }
}

# Write what the target reports into discovered.json (nics, virtualization: generated, never edited).
# ASSUMPTION; the installer names NICs like the installed system when both run the same kernel and udev rules.
def record-hardware [host: string, session: record] {
    let nics = remote $session ip -details -json link | nics-from-ip
    # Prints "none" and exits 1 on bare metal.
    let virtualization = remote $session sh -c 'systemd-detect-virt || true' | str trim
    record-discovered $host { nics: $nics, virtualization: $virtualization }
    print $"Recorded what ($session.target) reports in modules/personality/($host)/discovered.json: commit it"
}

# The ssh-keygen options for a services.openssh.hostKeys entry, as NixOS passes them; the comment defaults to the given one.
# REF; nixos/modules/services/networking/ssh/sshd.nix, the sshd-keygen service
def host-key-options [key: record, comment: string]: nothing -> list<string> {
    let bits = if $key.bits? == null { [] } else { ["-b" ($key.bits | into string)] }
    let rounds = if $key.rounds? == null { [] } else { ["-a" ($key.rounds | into string)] }
    let format = if ($key.openSSHFormat? | default false) { ["-o"] } else { [] }
    ["-t" $key.type ...$bits ...$rounds "-C" ($key.comment? | default $comment) ...$format]
}

# Build system.build attributes of the host (disko script, closure) from the repository root.
def build-host [host: string, attrs: list<string>]: nothing -> record {
    print $"Building ($host)"
    $attrs | reduce --fold {} {|attr, found|
        $found | insert $attr (^nix-build $"($host).nix" -A $"system.config.system.build.($attr)" --no-out-link | str trim)
    }
}

# Wait until ssh answers with the installed machine-id and the unit is active. No sign within the timeout is an ALERT error
# (exit 1): the host cannot report that it failed to come back.
def await-healthy-boot [session: record, machine_id: string, unit: string, timeout: duration] {
    let started = date now
    print $"Waiting up to ($timeout) for ($session.target) to boot the installed system and report ($unit) active"
    mut last = ""
    mut status = "no attempt yet"
    loop {
        if ((date now) - $started) > $timeout {
            error make { msg: $"ALERT: ($session.target) gave no sign of a healthy boot within ($timeout): ($status). It may still be booting, or wait for an unlock: check its console." }
        }
        let argv = remote-argv ($session | update opts {|s| [...$s.opts "-o" "BatchMode=yes"] }) sh -c $"cat /etc/machine-id; systemctl is-active ($unit)"
        let reply = do { run-external ...$argv } | complete
        let lines = $reply.stdout | lines
        let state = $lines | get 1? | default "unknown"
        let waited = (date now) - $started
        if $reply.exit_code == 255 {
            $status = "no ssh login yet"
        } else if ($lines | get 0?) != $machine_id {
            $status = "ssh answers, but not with the installed machine-id"
        } else if $state != "active" {
            $status = $"($unit) is ($state)"
        } else {
            print $"($session.target) is up: ($unit) active after ($waited | format duration sec)"
            return
        }
        if $status != $last {
            print $"  ($waited | format duration sec): ($status)"
            $last = $status
        }
        if ((date now) - $started) > $timeout {
            error make { msg: $"ALERT: ($session.target) gave no sign of a healthy boot within ($timeout): ($status). It may still be booting, or wait for an unlock: check its console." }
        }
        sleep 10sec
    }
}

# Make sure the tang server of the host has keys and record their thumbprint in discovered.json for the other hosts to
# check. In the installer this runs before the first boot, so the thumbprint is known before the host serves.
def init-tang-server [host: string, session: record] {
    let thumbprint = remote $session ...(helper-argv $session "tang-arm") | str trim
    # base64url of a SHA-256
    if not ($thumbprint =~ '^[A-Za-z0-9_-]{43}$') {
        error make { msg: $"tang-arm on ($session.target) printed no thumbprint: '($thumbprint)'" }
    }
    record-discovered $host { tangThumbprint: $thumbprint }
    print $"Recorded the tang thumbprint of ($host): commit discovered.json, and run deploy.nu bind-volumes-to-tang for the other hosts"
}

# Add the LAN tang servers as a LUKS keyslot of every root volume (proesmans.unlock.binding): the helper proves the new
# keyslot opens the volume, then removes the old ones. The recovery passphrase stays valid. $root_key makes its handle,
# only when there is something to bind.
def bind-root-volumes-to-tang [host: string, session: record, root_key: closure] {
    let binding = binding $host
    if ($binding.unarmed | is-not-empty) {
        print $"No tang thumbprint recorded yet, so left out for ($host): ($binding.unarmed | str join ', ')"
    }
    if $binding.sss == null {
        print $"No tang server has a recorded thumbprint: the volumes of ($host) keep the recovery key only. Run deploy.nu init-tang-server for a peer, then deploy.nu bind-volumes-to-tang ($host) <target>"
        return
    }
    let handle = do $root_key
    secret pipe-into $handle ...(remote-argv $session ...(helper-argv $session "deploy-rebind-volumes") ($binding.sss | to json --raw))
}

# Record the public initrd SSH host keys in discovered.json, to verify the host when typing the recovery passphrase.
def record-initrd-host-keys [host: string, session: record] {
    let keys = remote $session ...(helper-argv $session "deploy-initrd-public-keys") | lines | each {|line| $line | str trim } | where {|line| $line != "" }
    for key in $keys {
        if not ($key =~ $PUBLIC_KEY) {
            error make { msg: $"deploy-initrd-public-keys on ($session.target) printed something that is not a public key" }
        }
    }
    record-discovered $host { initrdSshPublicKeys: $keys }
    print $"Recorded the initrd SSH host keys of ($host): commit discovered.json"
}

# --- secrets ---

def read-recipients [file: string]: nothing -> list<string> {
    open --raw $file | lines | each {|line| $line | str trim } | where {|line| $line != "" and not ($line | str starts-with "#") }
}

def write-recipients [file: string, recipients: list<string>] {
    [$RECIPIENTS_HEADER ...$recipients] | str join "\n" | $"($in)\n" | save --force $file
}

# The master identity as a held handle (null: --optional and Enter): from DEPLOY_MASTER_KEY_FILE, else asked for. Its
# recipient must be a master recipient; the master recipients are created from it when the file is missing.
def unlock-master-key [--optional]: nothing -> any {
    let from_file = ($env.DEPLOY_MASTER_KEY_FILE? | is-not-empty)
    let source = if $from_file {
        secret from-age $env.DEPLOY_MASTER_KEY_FILE
    } else {
        secret prompt (if $optional { "age master key (Enter when it is lost): " } else { "age master key: " }) --optional=$optional
    }
    let held = secret hold $source --match '^[^[:space:]]+$' --optional=($optional and not $from_file)
    if $held == null {
        return null
    }
    let recipient = try { secret recipient $held } catch { error make { msg: "the master key is not an age identity" } }
    if not ($MASTER_RECIPIENTS | path exists) {
        write-recipients $MASTER_RECIPIENTS [$recipient]
        print $"Created ($MASTER_RECIPIENTS) with ($recipient)"
    }
    let recipients = read-recipients $MASTER_RECIPIENTS
    if $recipient not-in $recipients {
        error make { msg: $"the recipient of the master key, ($recipient), is not in ($MASTER_RECIPIENTS): ($recipients | str join ', ')" }
    }
    $held
}

def secret-path [host: string, name: string]: nothing -> string {
    $"modules/personality/($host)/secrets/($name).age"
}

# The handle of a volume key of the host, generated once: when its file exists it is only read, never made again.
def ensure-generated-secret [master: record, host: string, key: record, --no-generate]: nothing -> record {
    let file = secret-path $host $key.name
    if ($file | path exists) {
        return (secret from-age $file --identity $master)
    }
    if $no_generate {
        error make { msg: $"($file) is missing: ($host) runs with a root key that is not in the repository, restore the file" }
    }
    let generator = if $key.generate == "passphrase" { secret random chars $key.length } else { secret random hex $key.length }
    secret store $generator $file
    print $"Generated ($key.name) of ($host): commit ($file)"
    secret from-age $file --identity $master
}

def require-secret-files [secrets: table] {
    for secret in $secrets {
        if not ($secret.file | path exists) {
            let host = $secret.file | path split | get 2
            error make { msg: $"($secret.file) is missing: create it with deploy.nu edit-secret ($host) ($secret.name)" }
        }
    }
}

# Push every secret of the host into its credential store, then remove the credentials that the configuration no longer names.
def deliver-host-secrets [session: record, host: string, secrets: table, master: any] {
    if ($secrets | is-empty) {
        print $"no secrets for ($host)"
    }
    for secret in $secrets {
        secret pipe-into (secret from-age $secret.file --identity $master) ...(remote-argv $session ...(helper-argv $session "deploy-store-credential") $secret.name)
        print $"Pushed ($secret.name) to ($host)"
    }
    let stored = remote $session ...(helper-argv $session "deploy-list-credentials") | lines | where {|line| $line != "" }
    for name in $stored {
        if $name not-in ($secrets | get name) {
            remote $session ...(helper-argv $session "deploy-remove-credential") $name
            print $"Removed credential ($name) from ($host)"
        }
    }
}

# git is the undo of a failed rotation: it has to be clean where the rotation writes.
def git-guard [] {
    let dirty = ^git status --porcelain -- $MASTER_RECIPIENTS ':(glob)modules/personality/*/secrets/**' | str trim
    if ($dirty | is-not-empty) {
        error make { msg: "commit or restore the changes to modules/secrets/master.recipients and modules/personality/*/secrets first: git is the undo of a failed run" }
    }
}

# --- run wrapper ---

def environment-problem []: nothing -> any {
    if ($env.SOPS_AGE_KEY? | is-not-empty) {
        return "SOPS_AGE_KEY is set: unset it, deploy.nu asks for the master key itself"
    }
    let runtime = $env.XDG_RUNTIME_DIR?
    if ($runtime | is-empty) {
        return "XDG_RUNTIME_DIR is not set"
    }
    if (^stat --file-system --format %T $runtime | str trim) != "tmpfs" {
        return $"($runtime) is not a tmpfs, secrets and private host keys would reach a disk"
    }
    null
}

# Every command runs in here: environment checks, the repository root as working directory, and a private 0700 run directory
# on the tmpfs (askpass shim, known_hosts, extra-files tree, edit buffer), removed on every exit path. Failure prints one
# line and exits 1. Held secrets need no cleanup: their holders end with nu.
def with-run-dir [body: closure] {
    let problem = environment-problem
    if $problem != null {
        print --stderr $"deploy.nu: ($problem)"
        exit 1
    }
    # Relative to where the operator stands, so before the change of directory.
    if ($env.DEPLOY_MASTER_KEY_FILE? | is-not-empty) {
        $env.DEPLOY_MASTER_KEY_FILE = $env.DEPLOY_MASTER_KEY_FILE | path expand
    }
    cd ($env.FILE_PWD | path dirname)
    let dir = ^mktemp --directory -p $env.XDG_RUNTIME_DIR deploy-host-XXXXXX | str trim
    let failure = try { do $body $dir; null } catch {|error| $error.msg }
    rm --recursive --force $dir
    if $failure != null {
        print --stderr $"deploy.nu: ($failure)"
        exit 1
    }
}

# ============================================================ commands

# Provision a fresh machine over ssh: install, reboot, wait for a healthy boot. Every local check passes before the target
# is touched; exits 1 when a check or step fails.
#
# Flow:
#   1. Make missing volume keys; asks for your age master key when the host has any key or secret.
#   2. Install with nixos-anywhere as the nixos user of the installer.
#   3. With the installed system still mounted: place data keys, push secrets, make tang keys, bind volumes to the tang
#      servers, record host keys and hardware, each only when the host needs it. Each is also a subcommand, to retry it.
#   4. Reboot and wait for a healthy boot (`deploy.nu boot-installed`). No healthy boot within --boot-timeout fails with an
#      ALERT error. Afterwards the host is reached as deploy-user.
@example "Provision beta on the booted bootstrap ISO" "deploy.nu install beta nixos@bootstrap.local"
def "main install" [
    host: string # Host entrypoint at the repository root, <host>.nix
    installer: string # ssh target of the booted installer, like nixos@bootstrap.local
    --no-reboot # Stop before the reboot, installed system still mounted; finish with `deploy.nu boot-installed`
    --login: string # ssh target of the installed system, default deploy-user@<address of the host>
    --boot-timeout: duration = 5min # Time to wait for a healthy boot
] {
    with-run-dir {|dir|
        validate-host $host
        let session = open-ssh-session $host $installer "installer" $dir
        load-env $session.env

        # Local work before the target is touched; a host without keys and secrets never asks for the master key.
        let facts = host-facts $host
        let volume_keys = volume-keys $host
        let secrets = host-secrets $host
        require-secret-files $secrets
        let master = if ($volume_keys | is-not-empty) or ($secrets | is-not-empty) { unlock-master-key } else { null }
        let keys = $volume_keys | each {|key| { key: $key, handle: (ensure-generated-secret $master $host $key) } }

        let build = build-host $host ["diskoScript" "toplevel"]

        if not (succeeds $session grep --quiet 'VARIANT_ID=.*installer' /etc/os-release) {
            error make { msg: $"($installer) is not a NixOS installer, or ssh failed: boot the bootstrap ISO" }
        }
        # The credentials are sealed to the TPM; fail now, not after the install.
        if $facts.tpm and not (succeeds $session test -c /dev/tpmrm0) {
            error make { msg: $"($installer) has no TPM 2.0 \(/dev/tpmrm0), and the facts of ($host) say it has one" }
        }

        # nixos-anywhere unpacks the extra files before it installs the boot loader, so the boot entries carry this machine-id.
        let tree = $dir | path join "extra-files"
        mkdir ($tree | path join "etc")
        let machine_id = random uuid | str replace --all "-" ""
        $"($machine_id)\n" | save --force ($tree | path join "etc" "machine-id")
        ^chmod 0444 ($tree | path join "etc" "machine-id")
        # The initrd keys go at their path in the installed root, where every boot loader installation copies them into the
        # initrd. Not secret: the initrd is on the unencrypted ESP. The sshd keys are pinned for later sessions.
        let initrd_keys = if $facts.encrypted { initrd-host-keys $host } else { [] }
        let wanted = [
            ...(ssh-host-keys $host | each {|key| { key: $key, comment: $host, initrd: false } })
            ...($initrd_keys | each {|key| { key: $key, comment: $"initrd-($host)", initrd: true } })
        ]
        let public_keys = $wanted | each {|entry|
            let file = $tree | path join ($entry.key.path | str trim --left --char "/")
            mkdir ($file | path dirname)
            ^ssh-keygen -q ...(host-key-options $entry.key $entry.comment) -N "" -f $file
            if $entry.initrd { null } else { ^ssh-keygen -y -f $file | split row " " | first 2 | str join " " }
        } | compact
        ^find $tree -type d -exec chmod 0755 "{}" +

        print $"Installing ($host) with machine-id ($machine_id)"
        let substitute = if $facts.deploy == "push" { ["--no-substitute-on-destination"] } else { [] }
        try {
            with-secrets ($keys | each {|entry| $entry.handle }) {|paths|
                let disk_keys = $keys | zip $paths | each {|pair| ["--disk-encryption-keys" $pair.0.key.installerPath $pair.1] } | flatten
                anywhere --phases kexec,disko,install ...$substitute ...$disk_keys --extra-files $tree --store-paths $build.diskoScript $build.toplevel $installer
            }
        } finally {
            rm --recursive --force $tree
        }

        # ASSUMPTION; the ESP is mounted at /boot, so it is at /mnt/boot now.
        let entries = remote $session sudo --non-interactive ls $ENTRIES_DIR | lines | where {|name| $name =~ '^nixos-.*\.conf$' }
        if ($entries | is-empty) {
            error make { msg: $"no boot entries in ($ENTRIES_DIR) of the target" }
        }
        for name in $entries {
            let lines = remote $session sudo --non-interactive cat $"($ENTRIES_DIR)/($name)" | lines
            if not ($"machine-id ($machine_id)" in $lines) {
                error make { msg: $"boot entry ($name) does not carry machine-id ($machine_id)" }
            }
        }
        print $"($entries | length) boot entries carry machine-id ($machine_id)"

        # The data keys open the other volumes once the encrypted root is open.
        for entry in ($keys | where {|entry| $entry.key.rootPath != null }) {
            remote $session sudo --non-interactive install -d -m 0700 $"/mnt(($entry.key.rootPath | path dirname))"
            secret pipe-into $entry.handle ...(remote-argv $session sudo --non-interactive install -m 0400 /dev/stdin $"/mnt($entry.key.rootPath)")
        }

        deliver-host-secrets $session $host $secrets $master
        if "tang" in ($facts.services | columns) {
            init-tang-server $host $session
        }
        if $facts.encrypted {
            bind-root-volumes-to-tang $host $session { $keys | where {|entry| $entry.key.role == "root" } | first | get handle }
            record-initrd-host-keys $host $session
        }
        record-discovered $host { sshHostPublicKeys: $public_keys }
        print $"Recorded the sshd host keys of ($host): commit discovered.json"
        record-hardware $host $session

        if $no_reboot {
            print $"Not rebooting: run `deploy.nu boot-installed ($host) ($installer)` when the machine may boot the installed system"
            return
        }
        let installed = make-session $host ($login | default $"deploy-user@($facts.address)") "host" $dir
        anywhere --phases kexec,reboot --store-paths $build.diskoScript $build.toplevel $installer
        await-healthy-boot $installed $machine_id (health-unit $host) $boot_timeout
    }
}

# Reboot into the installed system and wait for a healthy boot: the last step of install.
@example "Reboot after a manual fix" "deploy.nu boot-installed beta nixos@bootstrap.local"
def "main boot-installed" [
    host: string # Host entrypoint at the repository root, <host>.nix (nixos-anywhere needs its store paths)
    installer: string # ssh target of the installer with the installed system mounted at /mnt
    --login: string # ssh target of the installed system, default deploy-user@<address of the host>
    --boot-timeout: duration = 5min # Time to wait for a healthy boot
] {
    with-run-dir {|dir|
        validate-host $host
        let session = open-ssh-session $host $installer "installer" $dir
        load-env $session.env
        let machine_id = remote $session sudo --non-interactive cat /mnt/etc/machine-id | str trim
        let build = build-host $host ["diskoScript" "toplevel"]
        let installed = make-session $host ($login | default $"deploy-user@((host-facts $host).address)") "host" $dir
        anywhere --phases kexec,reboot --store-paths $build.diskoScript $build.toplevel $installer
        await-healthy-boot $installed $machine_id (health-unit $host) $boot_timeout
    }
}

# Deliver the secrets of the host as systemd credentials (proesmans.secrets) and remove credentials the configuration no
# longer names. Targets the installer (nixos@…, installed system mounted at /mnt) or the running host (deploy-user).
# Asks for your age master key only when the host has secrets.
@example "Push the secrets of builder" "deploy.nu push-secrets builder deploy-user@builder.local"
def "main push-secrets" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh target: nixos@<installer> or the running host
] {
    with-run-dir {|dir|
        validate-host $host
        let session = open-ssh-session $host $target (target-kind $target) $dir
        load-env $session.env
        let secrets = host-secrets $host
        require-secret-files $secrets
        let master = if ($secrets | is-empty) { null } else { unlock-master-key }
        deliver-host-secrets $session $host $secrets $master
    }
}

# Add the LAN tang servers as a LUKS keyslot of a running encrypted host, so they can decrypt its volumes after a reboot
# (modules/unlock). Replaces the keyslot it had: run again when the tang servers change. Tang servers without a recorded
# thumbprint are left out and reported. Records the public initrd SSH host keys in discovered.json.
# Asks for your age master key: the recovery passphrase authorizes the LUKS header change.
@example "Register the tang servers for beta" "deploy.nu bind-volumes-to-tang beta deploy-user@beta.local"
def "main bind-volumes-to-tang" [
    host: string # Host entrypoint at the repository root, <host>.nix; its facts say encrypted = true
    target: string # ssh target of the running host, deploy-user@<address>
] {
    with-run-dir {|dir|
        validate-host $host
        if not (host-facts $host).encrypted {
            error make { msg: $"($host) has no encrypted disks (the encrypted fact is false)" }
        }
        let session = open-ssh-session $host $target "host" $dir
        let root = volume-keys $host | where {|key| $key.role == "root" } | first
        bind-root-volumes-to-tang $host $session { ensure-generated-secret (unlock-master-key) $host $root --no-generate }
        record-initrd-host-keys $host $session
    }
}

# Make the tang keys of a running host and record their thumbprint in discovered.json, which other hosts check when they
# register its tang server. For a host installed before it had a tang fact, or whose tang keys changed.
@example "Record the tang thumbprint of beta" "deploy.nu init-tang-server beta deploy-user@beta.local"
def "main init-tang-server" [
    host: string # Host entrypoint at the repository root, <host>.nix; it has a services.tang fact
    target: string # ssh target of the running host, deploy-user@<address>
] {
    with-run-dir {|dir|
        validate-host $host
        if "tang" not-in ((host-facts $host).services | columns) {
            error make { msg: $"($host) has no services.tang fact" }
        }
        let session = open-ssh-session $host $target "host" $dir
        init-tang-server $host $session
    }
}

# Record the MAC address of every physical NIC and the virtualization in modules/personality/<host>/discovered.json.
# Works on the installer and the installed system.
@example "Record the facts of the installed builder" "deploy.nu record-hardware builder deploy-user@builder.local"
def "main record-hardware" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh target of the running machine: nixos@<installer> or the running host
] {
    with-run-dir {|dir|
        validate-host $host
        let session = open-ssh-session $host $target (target-kind $target) $dir
        load-env $session.env
        record-hardware $host $session
    }
}

# Create or edit one external secret in your $env.EDITOR: modules/personality/<host>/secrets/<name>.age, encrypted to the
# master recipients only. Asks for your age master key. The editor works on a decrypted copy in a private tmpfs directory;
# its own swap and backup files are its business.
@example "Replace the log webhook URL of builder" "deploy.nu edit-secret builder discord-log-webhook"
def "main edit-secret" [
    host: string # The folder modules/personality/<host> that holds the secret
    name: string # The name of the secret, its file is secrets/<name>.age in that folder
] {
    with-run-dir {|dir|
        validate-host $host
        if not ($name =~ $SECRET_NAME) {
            error make { msg: $"a secret name is letters, digits, - and _, got '($name)'" }
        }
        let master = unlock-master-key
        let file = secret-path $host $name
        let edit = $dir | path join "edit"
        ^mkdir -m 0700 $edit
        let buffer = $edit | path join $name
        let original = $"($buffer).orig"
        if ($file | path exists) {
            ^rage --decrypt -i $master.path -o $buffer $file
            ^cp $buffer $original
        } else {
            ^touch $buffer $original
        }
        let editor = $env.EDITOR? | default "vi" | split row " " | where {|word| $word != "" }
        run-external ...$editor $buffer
        if (do { ^cmp -s $buffer $original } | complete).exit_code == 0 {
            print $"($file) unchanged"
            return
        }
        if (do { ^test -s $buffer } | complete).exit_code != 0 {
            error make { msg: $"empty secret, ($file) kept" }
        }
        secret store --replace (secret from-cmd [cat $buffer]) $file
        print $"Wrote ($file): commit it"
    }
}

# Replace the master key: re-encrypt every secret file to new master recipients. Asks for the current key and for the new
# one, or takes the recipients of --new-recipients (several, or hardware keys). Commits nothing; git undoes a run that
# failed halfway. Whoever has the old key and an old copy of the files still reads them: when the old key leaked, use
# regenerate-all-secrets.
@example "Swap the master key" "deploy.nu rotate-master-key"
def "main rotate-master-key" [
    --new-recipients: path # A file of age recipients, one per line, instead of a new key that is asked for
] {
    # Expand before the run changes to the repository root.
    let recipients_file = if $new_recipients == null { null } else { $new_recipients | path expand }
    with-run-dir {|dir|
        git-guard
        let current = unlock-master-key
        let old = read-recipients $MASTER_RECIPIENTS
        let new = if $recipients_file == null {
            [(secret recipient (secret hold (secret prompt "new age master key: ") --match '^[^[:space:]]+$'))]
        } else {
            let listed = read-recipients $recipients_file
            if ($listed | is-empty) or (("" | ^rage --encrypt -R $recipients_file -o /dev/null | complete).exit_code != 0) {
                error make { msg: $"($recipients_file) holds no valid age recipients" }
            }
            $listed
        }
        if ($new | sort) == ($old | sort) {
            error make { msg: "the new master recipients are the current ones" }
        }
        let staged = $dir | path join "new.recipients"
        write-recipients $staged $new
        for file in (glob modules/personality/*/secrets/*.age) {
            secret store --replace --recipients $staged (secret from-age $file --identity $current) $file
        }
        write-recipients $MASTER_RECIPIENTS $new
        print $"Master recipients are now ($new | str join ', '): commit modules/secrets/master.recipients and modules/personality/*/secrets. Whoever has the old key and the git history still reads the old values: use regenerate-all-secrets when it leaked."
    }
}

# Start all secrets over: for a leaked or lost master key, or to create the first secrets. Asks for the current master key
# (Enter when lost) and a new one, then:
#   - generates every volume key again, for every deployable host;
#   - asks again for every external secret (third-party issued, proesmans.secrets), printing where to rotate it; Enter keeps
#     the current value when the current master key can decrypt it;
#   - deletes every other file in the secrets folders.
# Commits nothing. Refuses uncommitted secret changes so git can undo a run that fails halfway; everything is staged
# before anything is deleted.
# GOTCHA; a deployed host keeps its old secrets and volume keys: reinstall the hosts listed at the end.
@example "Create the secrets, or start them over" "deploy.nu regenerate-all-secrets"
def "main regenerate-all-secrets" [] {
    with-run-dir {|_dir|
        git-guard
        let current = unlock-master-key --optional
        let new = secret hold (secret prompt "new age master key: ") --match '^[^[:space:]]+$'
        let recipient = try { secret recipient $new } catch { error make { msg: "the new master key is not an age identity" } }
        if $current != null and (secret recipient $current) == $recipient {
            error make { msg: "the new master key is the current one" }
        }
        let secrets = all-secrets

        let stage = ^mktemp --directory -p . .deploy-host-staging-XXXXXX | str trim
        try {
            let recipients = $stage | path join "master.recipients"
            write-recipients $recipients [$recipient]
            # One prompt per file, however many hosts name it.
            mut staged = []
            mut unset = []
            for file in ($secrets | get file | uniq) {
                let named = $secrets | where file == $file
                print $"($file): ($named | first | get rotate)"
                let keeps = $current != null and ($file | path exists) and ((^rage --decrypt -i $current.path -o /dev/null $file | complete).exit_code == 0)
                let prompt = if $keeps { "new value (Enter keeps the current value): " } else { "new value: " }
                let entered = secret hold (secret prompt $prompt --optional) --optional
                let target = $stage | path join "files" $file
                if $entered != null {
                    secret store --recipients $recipients $entered $target
                    secret release $entered
                    $staged = $staged | append $file
                } else if $keeps {
                    secret store --recipients $recipients (secret from-age $file --identity $current) $target
                    $staged = $staged | append $file
                } else {
                    $unset = $unset | append ($named | first | select host name)
                }
            }

            # Everything is answered: replace.
            for folder in (glob modules/personality/*/secrets) {
                rm --recursive --force $folder
            }
            ^mv -f $recipients $MASTER_RECIPIENTS
            for file in $staged {
                mkdir ($file | path dirname)
                ^mv $"($stage)/files/($file)" $file
            }
            let hosts = deployable-hosts
            for host in $hosts {
                for key in (volume-keys $host) {
                    ensure-generated-secret $new $host $key | ignore
                }
            }

            print $"Master recipient is now ($recipient): commit modules/secrets/master.recipients and modules/personality/*/secrets"
            if ($unset | is-not-empty) {
                print $"Not set, add them with deploy.nu edit-secret <host> <name>: ($unset | each {|entry| $'($entry.host) ($entry.name)' } | str join ', ')"
            }
            # ASSUMPTION; a host with a discovered.json was deployed.
            let deployed = $hosts | where {|host| $"modules/personality/($host)/discovered.json" | path exists }
            if ($deployed | is-not-empty) {
                print $"Installed with the old secrets, reinstall them \(then push-secrets): ($deployed | str join ', ')"
            }
        } finally {
            rm --recursive --force $stage
        }
    }
}
