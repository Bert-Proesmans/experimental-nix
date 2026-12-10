#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#bash nixpkgs#nixos-anywhere nixpkgs#nix nixpkgs#openssh nixpkgs#rage nixpkgs#sops nixpkgs#sshpass nixpkgs#coreutils --command nu --no-config-file

# File is the result of too much LLM, revisit later

const SEALER = "/nix/var/nix/profiles/system/sw/bin/seal-sops-age-key"
const ENTRIES_DIR = "/mnt/boot/loader/entries"
# ASSUMPTION; the target is a fresh machine: its host key changes with every boot of the live ISO (nixos-anywhere does the same).
const SSH = [ "-o" "UserKnownHostsFile=/dev/null" "-o" "StrictHostKeyChecking=no" "-o" "ConnectTimeout=10" ]
# Where the programs of the installed system run: in the chroot of the mounted installer, or on the running host.
const IN_INSTALLER = {
    prefix: ["sudo" "--non-interactive" "/run/current-system/sw/bin/nixos-enter" "--root" "/mnt" "--"]
    bin: "/nix/var/nix/profiles/system/sw/bin"
}
const ON_HOST = {
    prefix: ["sudo" "--non-interactive"]
    bin: "/run/current-system/sw/bin"
}

const SECRETS_GLOB = "modules/personality/*/secrets"
const SECRET_NAME = '^[A-Za-z0-9_-]+$'

# Provision a fresh machine over ssh, from the repository root: install the host, reboot it and wait until it comes back
# healthy. Every local check passes before the target is touched; exits 1 when a check or a step fails.
#
# Flow:
#   1. Make the secrets the host needs when they are missing. Asks for your age master secret key when it has any.
#   2. Install the host with nixos-anywhere.
#   3. While the installed system is still mounted: seal, make the tang keys, register the tang servers in the LAN as a
#      LUKS keyslot, and discover, each only when the host needs it. Each of these is also a subcommand, to retry it after
#      a failure.
#   4. Reboot and wait for a healthy boot (`deploy-host reboot`). The host cannot report that it failed to come back, so
#      no healthy boot within --boot-timeout fails with an ALERT error.
@example "Provision beta on the booted bootstrap ISO" "deploy-host beta nixos@bootstrap.local --login bert-proesmans@beta.local"
def main [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh target of the booted installer, like nixos@bootstrap.local
    --no-reboot # Stop before the reboot, with the installed system mounted on the target: finish with `deploy-host reboot`
    --login: string # ssh target of the installed system, default bert-proesmans@<address of the target>: pass it when that address is a name of the installer
    --boot-timeout: duration = 5min # Time to wait for a healthy boot
] {
    check-host $host
    ssh-login $target

    # Before the build: re-encrypting changes the secret files that end up in the closure.
    let facts = host-facts $host
    let seals = seals-age-key $host
    if $facts.encrypted or $seals {
        ensure-master
    }
    let key = if $seals { host-age-key $host } else { null }
    let unlock = unlock-for $host
    if $seals {
        # The host may not be a recipient yet of every file it reads:
        #   - a new host: host-age-key just made its age identity, so no file is encrypted to it yet;
        #   - its configuration just started reading an existing file;
        #   - its age identity was made anew, for example by `deploy-host reset`.
        sync-recipients (all-readers)
    }

    let build = build-host $host

    if not (succeeds $target grep --quiet 'VARIANT_ID=.*installer' /etc/os-release) {
        error make { msg: $"($target) is not a NixOS installer, or ssh failed: boot the bootstrap ISO" }
    }
    # Sealing needs the TPM resource manager; cheaper to find out now than after the install.
    if $key != null and not (succeeds $target test -c /dev/tpmrm0) {
        error make { msg: $"($target) has no TPM 2.0 (/dev/tpmrm0)" }
    }

    # nixos-anywhere unpacks the extra files before it installs the boot loader, so the boot entries carry this machine-id.
    let extra_files = ^mktemp --directory | str trim
    mkdir ($extra_files | path join "etc")
    # Same shape as `systemd-id128 new`: a version 4 UUID without dashes.
    let machine_id = random uuid | str replace --all "-" ""
    $"($machine_id)\n" | save --force ($extra_files | path join "etc" "machine-id")
    ^chmod 0444 ($extra_files | path join "etc" "machine-id")
    if $unlock != null {
        # The initrd ssh host keys are generated on this machine and unpacked on the target at their path in the installed
        # root. Every boot loader installation copies them from that path into the initrd: nixos-install in the installer,
        # then every switch on the deployed host, so they stay there. Not secrets: the initrd is on the unencrypted ESP.
        for key in $unlock.host_keys {
            let file = $extra_files | path join ($key.path | str trim --left --char "/")
            mkdir ($file | path dirname)
            ^ssh-keygen -q ...(host-key-options $key $"initrd-($host)") -N "" -f $file
        }
    }

    print $"Installing ($host) with machine-id ($machine_id)"
    let recovery = if $unlock == null { "" } else { $unlock.recovery }
    let zfs_key = if $unlock == null or $unlock.zfs == null { "" } else { $unlock.zfs.key }
    let substitute = if $facts.deploy == "push" { ["--no-substitute-on-destination"] } else { [] }
    with-env { LUKS_RECOVERY: $recovery, ZFS_KEY: $zfs_key } {
        anywhere --phases kexec,disko,install ...$substitute --extra-files $extra_files --store-paths $build.disko $build.system $target
    }
    rm --recursive --force $extra_files

    # ASSUMPTION; the ESP is mounted at /boot, so it is at /mnt/boot now.
    let entries = remote $target sudo --non-interactive ls $ENTRIES_DIR | lines | where {|name| $name =~ '^nixos-.*\.conf$' }
    if ($entries | is-empty) {
        error make { msg: $"no boot entries in ($ENTRIES_DIR) of the target" }
    }
    for name in $entries {
        let lines = remote $target sudo --non-interactive cat $"($ENTRIES_DIR)/($name)" | lines
        if not ($"machine-id ($machine_id)" in $lines) {
            error make { msg: $"boot entry ($name) does not carry machine-id ($machine_id)" }
        }
    }
    print $"($entries | length) boot entries carry machine-id ($machine_id)"

    if $unlock != null and $unlock.zfs != null {
        remote $target sudo --non-interactive install -d -m 0700 $"/mnt($unlock.zfs.path | path dirname)"
        $unlock.zfs.key | remote $target sudo --non-interactive install -m 0400 /dev/stdin $"/mnt($unlock.zfs.path)"
    }

    seal $target $key
    if "tang" in ($facts.services | columns) {
        arm-tang $host $target $IN_INSTALLER
    }
    if $unlock != null {
        bind-volumes $host $target $IN_INSTALLER $unlock.recovery
        record-initrd-keys $host $target $IN_INSTALLER
    }
    discover $host $target
    if $no_reboot {
        print $"Not rebooting: run `deploy-host reboot ($host) ($target)` when the machine may boot the installed system"
        return
    }
    reboot-target $build $target
    wait-healthy ($login | default (installed-login $target)) $machine_id (health-unit $host) $boot_timeout
}

# Seal the age identity of the host into the TPM of the installer machine, for the installed system mounted at /mnt.
# Retry this after a failed deploy-host run; it formats and installs nothing. Does nothing for a host without an age identity.
@example "Seal again after a failed run" "deploy-host seal beta nixos@bootstrap.local"
def "main seal" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh target of the installer with the installed system mounted at /mnt
] {
    check-host $host
    ssh-login $target
    seal $target (age-key-for $host)
}

# Reboot the installer machine into the installed system and wait for a healthy boot: the last step of deploy-host.
@example "Reboot after a manual fix" "deploy-host reboot beta nixos@bootstrap.local --login bert-proesmans@beta.local"
def "main reboot" [
    host: string # Host entrypoint at the repository root, <host>.nix: nixos-anywhere wants its store paths
    target: string # ssh target of the installer with the installed system mounted at /mnt
    --login: string # ssh target of the installed system, default bert-proesmans@<address of the target>: pass it when that address is a name of the installer
    --boot-timeout: duration = 5min # Time to wait for a healthy boot
] {
    check-host $host
    ssh-login $target
    let machine_id = remote $target sudo --non-interactive cat /mnt/etc/machine-id | str trim
    reboot-target (build-host $host) $target
    wait-healthy ($login | default (installed-login $target)) $machine_id (health-unit $host) $boot_timeout
}

# Record what the machine reports about itself in modules/personality/<host>/discovered.json: the MAC address of every
# physical NIC and the virtualization. Works on the installer and the installed system alike. Nothing is committed.
@example "Record the facts of the installed builder" "deploy-host discover builder bert-proesmans@builder.local"
def "main discover" [
    host: string # Host entrypoint at the repository root, <host>.nix
    target: string # ssh target of the running machine
] {
    check-host $host
    ssh-login $target
    discover $host $target
}

# Register the tang servers in the LAN as a LUKS keyslot of a running encrypted host, so they can decrypt its volumes after
# a reboot. Replaces the keyslot it had: run it again when the tang servers change. A tang server whose thumbprint is not
# recorded yet is left out and reported. Records the public initrd SSH host keys in discovered.json.
# Nothing is committed.
# Asks for your age master secret key: the recovery passphrase authorizes the change of the LUKS header.
@example "Register the tang servers for beta" "deploy-host unlock beta bert-proesmans@beta.local"
def "main unlock" [
    host: string # Host entrypoint at the repository root, <host>.nix; its facts say encrypted = true
    target: string # ssh target of the running host, with sudo without a password
] {
    check-host $host
    if not (host-facts $host).encrypted {
        error make { msg: $"($host) has no encrypted disks (the encrypted fact is false)" }
    }
    ssh-login $target
    ensure-master
    bind-volumes $host $target $ON_HOST (luks-recovery $host)
    record-initrd-keys $host $target $ON_HOST
}

# Make the tang keys of a running host and record their thumbprint in discovered.json, which the other hosts check when they
# register its tang server.
# For a host installed before it had a tang fact, or whose tang keys changed. Nothing is committed.
@example "Record the tang thumbprint of beta" "deploy-host tang beta bert-proesmans@beta.local"
def "main tang" [
    host: string # Host entrypoint at the repository root, <host>.nix; it has a services.tang fact
    target: string # ssh target of the running host, with sudo without a password
] {
    check-host $host
    if "tang" not-in ((host-facts $host).services | columns) {
        error make { msg: $"($host) has no services.tang fact" }
    }
    ssh-login $target
    arm-tang $host $target $ON_HOST
}

# Make the age identity of the host when it is missing, and encrypt every secret file it reads to it. Prints the recipient.
# Nothing is committed.
#
# Asks for your age master secret key; it reaches sops and rage only through the environment and stdin. A missing
# .sops.yaml is created with that key as the master recipient.
# ASSUMPTION; this script owns .sops.yaml: it rewrites the file, and the first `keys` entry is the master recipient.
@example "Create the key of beta before deploying it" "deploy-host age-key beta"
def "main age-key" [
    host: string # Host entrypoint at the repository root, <host>.nix
] {
    check-host $host
    ensure-master
    let key = host-age-key $host
    sync-recipients (all-readers)
    print $"age recipient of ($host): ($key | ^rage-keygen -y | str trim)"
}

# Edit one secret in your $env.EDITOR through sops: modules/personality/<host>/secrets/<name>.yaml, created when missing.
# The file belongs to the host that validates the value, and is encrypted to your master key and every host that reads it.
# Asks for your age master secret key.
@example "Replace the log webhook URL of builder" "deploy-host edit builder discord-log-webhook"
def "main edit" [
    host: string # The folder modules/personality/<host> that holds the secret
    name: string # The name of the secret, its file is secrets/<name>.yaml in that folder
] {
    check-host $host
    if not ($name =~ $SECRET_NAME) {
        error make { msg: $"a secret name is letters, digits, - and _, got '($name)'" }
    }
    ensure-master
    sync-recipients (all-readers)
    ^sops --config .sops.yaml edit (secret-file $host $name)
}

# Replace the master key: re-encrypt every secret file to a new master recipient, with a new data key. Nothing is committed;
# `git restore -- .sops.yaml 'modules/personality/*/secrets'` undoes a run that failed halfway.
#
# Asks for the current and the new age master secret key. Afterwards only the new one and the host identities
# decrypt. Whoever has the old key and an old copy of the files still reads them: when the old key leaked, use reset.
@example "Swap the master key" "deploy-host rotate-master"
def "main rotate-master" [] {
    $env.SOPS_AGE_KEY = prompt-master "current age master secret key"
    let old = master-recipient $env.SOPS_AGE_KEY
    let new_key = prompt-master "new age master secret key"
    let new = $new_key | ^rage-keygen -y | str trim
    if $new == $old {
        error make { msg: "the new master key is the current one" }
    }

    let swap = {|recipients: list<string>| $recipients | each {|recipient| if $recipient == $old { $new } else { $recipient } } }
    let config = open ".sops.yaml"
    save-sops-config {
        keys: (do $swap $config.keys)
        creation_rules: ($config.creation_rules | update key_groups {|rule|
            $rule.key_groups | update age {|group| do $swap $group.age }
        })
    }

    let secrets = secret-files
    # The current key decrypts for the new recipients, the new key for the new data key.
    for secret in $secrets {
        ^sops --config .sops.yaml updatekeys --yes $secret
    }
    $env.SOPS_AGE_KEY = $new_key
    for secret in $secrets {
        ^sops --config .sops.yaml rotate --in-place $secret
    }
    print $"Master recipient is now ($new): commit .sops.yaml and modules/personality/*/secrets"
}

# Start all secrets of the repository from scratch: when the master key leaked or was lost, or to create the first secrets.
# Asks for the current master key (Enter when it is lost) and for a new one, then:
#   - generates every secret that deploy-host generates itself again: age identities, LUKS recovery passphrases, ZFS keys;
#   - asks again for every external secret, one that a third party issues. Enter keeps the current value when the current
#     master key can decrypt it;
#   - deletes every other file in the secrets folders.
# Commits nothing. Refuses to start while .sops.yaml or the secrets folders have uncommitted changes, so that git can undo
# a run that fails halfway. To change only the master key, use `deploy-host rotate-master`.
# ASSUMPTION; an external secret is one line of text. Add a multi-line value afterwards with `deploy-host edit`.
# GOTCHA; a deployed host keeps its old secrets and cannot decrypt the new ones: reinstall the hosts that reset lists at
# the end.
@example "Create the secrets, or start them over" "deploy-host reset"
def "main reset" [] {
    if (^git status --porcelain -- .sops.yaml $":\(glob\)($SECRETS_GLOB)/**" | str trim | is-not-empty) {
        error make { msg: "commit or restore the changes to .sops.yaml and modules/personality/*/secrets first: git is the undo of a failed reset" }
    }
    let current = prompt-master "current age master secret key" --optional
    let new_key = prompt-master "new age master secret key"
    let new = $new_key | ^rage-keygen -y | str trim
    if ($current | is-not-empty) {
        let old = $current | ^rage-keygen -y | str trim
        if (".sops.yaml" | path exists) and (open ".sops.yaml" | get keys | first) != $old {
            error make { msg: $"the master recipient of .sops.yaml does not match the current key that was entered, ($old)" }
        }
        if $new == $old {
            error make { msg: "the new master key is the current one" }
        }
    }

    let readers = all-readers
    # One prompt per secret, however many hosts read it. Read now: the files are deleted below, and only the current key decrypts them.
    let external = $readers | select file key rotate | uniq
    let external = if ($current | is-empty) {
        $external | insert current null
    } else {
        with-env { SOPS_AGE_KEY: $current } {
            $external | insert current {|secret| current-value $secret }
        }
    }

    for folder in (glob $SECRETS_GLOB) {
        rm --recursive $folder
    }
    rm --force ".sops.yaml"
    $env.SOPS_AGE_KEY = $new_key
    master-recipient $new_key | ignore
    let hosts = deployable-hosts
    for host in $hosts {
        if (seals-age-key $host) {
            host-age-key $host | ignore
        }
        unlock-for $host | ignore
    }
    # Rules first, so the files written below get the right recipients.
    sync-recipients $readers

    mut unset = []
    for file in ($external | get file | uniq) {
        mut values = {}
        for secret in ($external | where file == $file) {
            print $"($file) ($secret.key): ($secret.rotate)"
            let keep = if $secret.current == null { "" } else { " (Enter keeps the current value)" }
            let entered = input --suppress-output $"new value($keep): " | str trim
            print ""
            let value = if ($entered | is-not-empty) { $entered } else { $secret.current }
            if $value == null {
                $unset = $unset ++ [$"($file) ($secret.key)"]
            } else {
                $values = $values | upsert ($secret.key | split row "/" | into cell-path) $value
            }
        }
        if ($values | is-not-empty) {
            $values | save-encrypted $file
        }
    }

    print $"Master recipient is now ($new): commit .sops.yaml and modules/personality/*/secrets"
    if ($unset | is-not-empty) {
        print $"Not set, add them with `deploy-host edit <host> <name>`: ($unset | str join ', ')"
    }
    # ASSUMPTION; a host with a discovered.json was deployed.
    let deployed = $hosts | where {|host| $"modules/personality/($host)/discovered.json" | path exists }
    if ($deployed | is-not-empty) {
        print $"Deployed with the old secrets, reinstall them: ($deployed | str join ', ')"
    }
}

# --- ssh ---

# Make `remote` and nixos-anywhere log in as the ssh user: with the key that ssh finds, otherwise with a password that is
# asked for and kept in $env.SSHPASS, which sshpass and `nixos-anywhere --env-password` read.
def --env ssh-login [target: string] {
    let with_key = try {
        ^ssh ...$SSH -o BatchMode=yes $target true
        true
    } catch {
        false
    }
    if $with_key {
        return
    }

    $env.SSHPASS = input --suppress-output $"ssh password of ($target): "
    print ""
    if not (succeeds $target "true") {
        error make { msg: $"ssh to ($target) failed with and without that password" }
    }
}

# Run a command on the target; the pipeline input is its stdin.
def --wrapped remote [target: string, ...command: string] {
    if ($env.SSHPASS? | is-empty) {
        ^ssh ...$SSH $target ...$command
    } else {
        ^sshpass -e ssh ...$SSH $target ...$command
    }
}

# nixos-anywhere, with the password of ssh-login when there is one, and $env.LUKS_RECOVERY and $env.ZFS_KEY (empty: none)
# as --disk-encryption-keys.
#
# GOTCHA; never pass a login key (-i, IdentityFile): nixos-anywhere logs in, uploads a generated key to
# ~/.ssh/authorized_keys of `nixos` and copies that file to root. With a login key, ssh-copy-id thinks the generated key is
# already authorized, never writes the file, and root refuses the key.
def --wrapped anywhere [...arguments: string] {
    let password = if ($env.SSHPASS? | is-empty) { [] } else { ["--env-password"] }
    # The keys reach the installer as files without ever being files here: bash hands nixos-anywhere pipes.
    # ASSUMPTION; nixos-anywhere reads each file once.
    # GOTCHA; bash closes the fd of `<(…)` when the command that made it ends, so `exec` keeps the pipes open on fds 3 and 4.
    let script = '
        keys=()
        if [ -n "$LUKS_RECOVERY" ]; then
            exec 3< <(printf %s "$LUKS_RECOVERY")
            keys+=(--disk-encryption-keys /tmp/luks-recovery.key /dev/fd/3)
        fi
        if [ -n "$ZFS_KEY" ]; then
            exec 4< <(printf %s "$ZFS_KEY")
            keys+=(--disk-encryption-keys /tmp/zfs-key /dev/fd/4)
        fi
        exec nixos-anywhere "${keys[@]}" "$@"
    '
    ^bash -c $script nixos-anywhere ...$password ...$arguments
}

# Whether a command succeeds on the target.
def --wrapped succeeds [target: string, ...command: string]: nothing -> bool {
    try {
        remote $target ...$command
        true
    } catch {
        false
    }
}

# --- steps on the target ---

# Skipped without a key: the host has nothing to seal.
def seal [target: string, key: any] {
    if $key == null {
        print "Skipping the TPM seal: no age identity for this host"
        return
    }

    # GOTCHA; the credential is bound to this TPM only, to no PCRs: anything that boots on this machine, including a live
    # ISO, can unseal the key. REF; systemd-creds(1), --tpm2-pcrs
    # The installer sees the same TPM as the installed system, so the plaintext key never lands on the disk of the target.
    print "Sealing the age identity into the TPM"
    # nixos-enter runs the sealing helper of the installed system, so the credential lands in the installed root.
    $key | remote $target ...$IN_INSTALLER.prefix $SEALER
    # Read it back: it only matches when the TPM unsealed the credential we just wrote.
    let unsealed = remote $target ...$IN_INSTALLER.prefix $"($IN_INSTALLER.bin)/systemd-creds" decrypt --name=sops-age-key /var/lib/sops-nix/age-key.cred - | str trim
    if $unsealed != $key {
        error make { msg: "the sealed credential does not decrypt to the age key" }
    }
}

# Write what the target reports into discovered.json of the host. The keys nics and virtualization are generated, never edited.
# ASSUMPTION; the NIC names are the ones of the system that answers. The installer names them like the installed system
# when both run the same kernel and udev rules, check the names of a host whose interfaces matter.
def discover [host: string, target: string] {
    let nics = remote $target ip -details -json link | nics-from-ip
    # Prints "none" and exits 1 on bare metal.
    let virtualization = remote $target "systemd-detect-virt || true" | str trim
    record-discovered $host { nics: $nics, virtualization: $virtualization }
    print $"Recorded what ($target) reports in modules/personality/($host)/discovered.json: commit it"
}

# Merge values into discovered.json of the host. Several steps write the file; each owns its keys.
def record-discovered [host: string, values: record] {
    let file = $"modules/personality/($host)/discovered.json"
    let existing = if ($file | path exists) { open $file } else { {} }
    $existing | merge $values | to json --indent 2 | save --force $file
}

# The ethernet interfaces that have a parent bus (PCI, vmbus, usb), so no bridges, tunnels or veth, from the output of
# `ip -details -json link`: the permanent MAC address by interface name, the current address when the driver reports no
# permanent one.
def nics-from-ip []: string -> record {
    from json
    | where {|nic| $nic.link_type == "ether" and ($nic.parentbus? != null) }
    | reduce --fold {} {|nic, found| $found | merge { ($nic.ifname): { mac: ($nic.permaddr? | default $nic.address) } } }
}

# The reboot phase of nixos-anywhere: exports ZFS pools, reboots, waits until the target is gone. `kexec` (a no-op on an
# installer) makes it log in as the ssh user, like the install did.
def reboot-target [build: record, target: string] {
    anywhere --phases kexec,reboot --store-paths $build.disko $build.system $target
}

# Wait until the host booted the installed system: ssh answers with the installed machine-id and the health unit is active.
# No sign within the timeout is the alert: an error, exit code 1.
def wait-healthy [login: string, machine_id: string, unit: string, timeout: duration] {
    let started = date now
    print $"Waiting up to ($timeout) for ($login) to boot the installed system and report ($unit) active"
    mut last = ""
    loop {
        let waited = (date now) - $started
        let reply = ^ssh ...$SSH -o BatchMode=yes $login $"cat /etc/machine-id; systemctl is-active ($unit)" | complete
        let lines = $reply.stdout | lines
        let state = $lines | get 1? | default "unknown"
        let status = if $reply.exit_code == 255 {
            "no ssh login yet"
        } else if ($lines | get 0?) != $machine_id {
            "ssh answers, but not with the installed machine-id"
        } else if $state != "active" {
            $"($unit) is ($state)"
        } else {
            print $"($login) is up: ($unit) active after ($waited | format duration "sec")"
            return
        }
        if $status != $last {
            print $"  ($waited | format duration "sec"): ($status)"
            $last = $status
        }
        if $waited > $timeout {
            error make { msg: $"ALERT: ($login) gave no sign of a healthy boot within ($timeout): ($status). It may still be booting, or wait for an unlock: check its console." }
        }
        sleep 10sec
    }
}

# The ssh target of the installed system: the user that the hosts give the operator, at the address of the installer target.
# That address still reaches the host after the reboot when it is an IP address, not when it is a name of the installer.
# ASSUMPTION; the installed system has the user bert-proesmans, and the key of the operator is in the ssh agent or a default
# key file.
def installed-login [target: string]: nothing -> string {
    $"bert-proesmans@($target | split row '@' | last)"
}

# The unit whose activity means that the booted host is healthy.
def health-unit [host: string]: nothing -> string {
    let expression = "(import ./HOST.nix { }).system.config.proesmans.health.enable or false" | str replace "HOST" $host
    if (^nix-instantiate --eval --expr $expression | str trim) == "true" { "health.target" } else { "multi-user.target" }
}

# --- unlock: recovery passphrase, tang servers, LUKS keyslots ---

# Single-quote a value for the shell on the other side: ssh joins its arguments into one command line.
def sh-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

# Ask for the master key once, when this scope does not have it yet.
def --env ensure-master [] {
    if ($env.SOPS_AGE_KEY? | is-empty) {
        $env.SOPS_AGE_KEY = prompt-master "age master secret key"
    }
}

# What an encrypted host needs before the install: its recovery passphrase, the host keys of the SSH server in its initrd
# and, with encrypted ZFS datasets, their key and its path. Null for a host that is not encrypted. Needs $env.SOPS_AGE_KEY.
def unlock-for [host: string]: nothing -> any {
    if not (host-facts $host).encrypted {
        return null
    }
    let config = unlock-config $host
    let zfs = if $config.zfsKeyFile == null {
        null
    } else {
        # 64 hexadecimal digits: the keyformat of the dataset
        { path: $config.zfsKeyFile, key: (master-secret $host "zfs-key" { random binary 32 | encode hex | str lowercase }) }
    }
    { recovery: (luks-recovery $host), host_keys: $config.initrdSshHostKeys, zfs: $zfs }
}

# The ssh-keygen options of a host key entry (type, and optionally bits, comment, openSSHFormat), the ones that NixOS passes
# for an entry of services.openssh.hostKeys. Without a comment of its own the key gets the given one.
# REF; nixos/modules/services/networking/ssh/sshd.nix, the sshd-keygen service
def host-key-options [key: record, comment: string]: nothing -> list<string> {
    let bits = if $key.bits? == null { [] } else { ["-b" ($key.bits | into string)] }
    let format = if ($key.openSSHFormat? | default false) { ["-o"] } else { [] }
    ["-t" $key.type ...$bits "-C" ($key.comment? | default $comment) ...$format]
}

# The unlock settings of the host: the tang servers to register and the initrd host keys. Evaluates the NixOS system.
def unlock-config [host: string]: nothing -> record {
    let expression = "(import ./HOST.nix { }).system.config.proesmans.unlock" | str replace "HOST" $host
    ^nix-instantiate --eval --strict --json --expr $expression | from json
}

# The recovery passphrase of the LUKS volumes of the host, generated once: 44 random letters and digits. Typed in the initrd
# when no tang server answers, and it authorizes changes of the LUKS header.
def luks-recovery [host: string]: nothing -> string {
    master-secret $host "luks-recovery" { random chars --length 44 }
}

# A secret that only your master key can decrypt: modules/personality/<host>/secrets/<name>.yaml with the key <name>,
# generated once by the closure. Encrypted by the catch-all rule of .sops.yaml. Needs $env.SOPS_AGE_KEY.
def master-secret [host: string, name: string, generate: closure]: nothing -> string {
    master-recipient $env.SOPS_AGE_KEY | ignore
    let file = secret-file $host $name
    if ($file | path exists) {
        return (^sops --config .sops.yaml decrypt --extract $'["($name)"]' $file | str trim)
    }
    let value = do $generate
    {} | insert $name $value | save-encrypted $file
    print $"Generated ($name) of ($host): commit ($file)"
    $value
}

# Make sure the tang server of the host has keys, and record their thumbprint in discovered.json for the other hosts to
# check. In the installer this runs before the first boot, so the thumbprint is known before the host serves.
def arm-tang [host: string, target: string, place: record] {
    let thumbprint = remote $target ...$place.prefix $"($place.bin)/tang-arm" | str trim
    # base64url of a SHA-256
    if not ($thumbprint =~ '^[A-Za-z0-9_-]{43}$') {
        error make { msg: $"tang-arm on ($target) printed no thumbprint: '($thumbprint)'" }
    }
    record-discovered $host { tangThumbprint: $thumbprint }
    print $"Recorded the tang thumbprint of ($host): commit discovered.json, and run `deploy-host unlock` for the other hosts"
}

# Record the public halves of the initrd SSH host keys in discovered.json, to check the host key when typing the recovery
# passphrase. Derived from the private keys at their path in the installed root.
def record-initrd-keys [host: string, target: string, place: record] {
    let keys = (unlock-config $host).initrdSshHostKeys | each {|key|
        # "<type> <base64> <comment>": the comment is left out.
        remote $target ...$place.prefix $"($place.bin)/ssh-keygen" -y -f $key.path | str trim | split row " " | first 2 | str join " "
    }
    record-discovered $host { initrdSshPublicKeys: $keys }
    print $"Recorded the initrd SSH host keys of ($host): commit discovered.json"
}

# Register the tang servers in the LAN as a LUKS keyslot of every volume of the host, so they can decrypt it after a reboot:
# add the new keyslot, prove that it opens the volume without the passphrase, then remove the old ones. The recovery
# passphrase stays valid.
def bind-volumes [host: string, target: string, place: record, recovery: string] {
    let binding = (unlock-config $host).binding
    if ($binding.unarmed | is-not-empty) {
        print $"No tang thumbprint recorded yet, so left out for ($host): ($binding.unarmed | str join ', ')"
    }
    if $binding.sss == null {
        print $"No tang server has a recorded thumbprint: the volumes of ($host) keep the recovery passphrase only. Run `deploy-host tang` for one, then `deploy-host unlock ($host) <target>`"
        return
    }
    let sss = $binding.sss | to json --raw
    for device in $binding.devices {
        let old = clevis-slots $target $place $device
        print $"Registering ($binding.sss.pins.tang | get url | str join ', ') as a keyslot of ($device)"
        $recovery | remote $target ...$place.prefix $"($place.bin)/clevis" luks bind -d $device -k - sss ($sss | sh-quote)
        let slot = clevis-slots $target $place $device | where {|slot| $slot not-in $old } | first
        # The new keyslot has to open the volume with the key from the tang servers alone, without anyone typing.
        let check = $"($place.bin)/clevis luks pass -d ($device) -s ($slot) | ($place.bin)/cryptsetup open --test-passphrase --key-file - ($device)"
        remote $target ...$place.prefix $"($place.bin)/bash" -c ($check | sh-quote)
        for slot in $old {
            $recovery | remote $target ...$place.prefix $"($place.bin)/clevis" luks unbind -d $device -s $slot -f
        }
    }
}

# The LUKS keyslots that clevis made for the device.
def clevis-slots [target: string, place: record, device: string]: nothing -> list<int> {
    # Exits 1 when the device has no clevis keyslot.
    let listing = try { remote $target ...$place.prefix $"($place.bin)/clevis" luks list -d $device } catch { "" }
    $listing | lines | parse --regex '^(?<slot>[0-9]+):' | each {|row| $row.slot | into int }
}

# --- host ---

# Every host that deploy-host deploys: an entrypoint <host>.nix at the repository root, and a `deploy` fact other than none.
def deployable-hosts []: nothing -> list<string> {
    ^nix-instantiate --eval --strict --json --expr "builtins.mapAttrs (_: host: host.deploy) (import ./modules/hosts/facts.nix { })"
    | from json
    | transpose "host" "deploy"
    | where {|row| $row.deploy != "none" and ($"($row.host).nix" | path exists) }
    | get host
}

# The disko script and system closure of the host, built from the repository root.
def build-host [host: string]: nothing -> record<disko: string, system: string> {
    print $"Building ($host)"
    {
        disko: (^nix-build $"($host).nix" -A system.config.system.build.diskoScript --no-out-link | str trim)
        system: (^nix-build $"($host).nix" -A system.config.system.build.toplevel --no-out-link | str trim)
    }
}

# The facts of a host (modules/hosts/schema.nix validates them, derived values like fqdn included), as a record.
def host-facts [host: string]: nothing -> record {
    let expression = "(import ./modules/hosts/facts.nix { }).HOST" | str replace "HOST" $host
    ^nix-instantiate --eval --strict --json --expr $expression | from json
}

def check-host [host: string] {
    # The host name ends up in a file name, a nix expression and a regex.
    if not ($host =~ '^[a-z][a-z0-9-]*$') {
        error make { msg: $"host must be a plain name like beta, got '($host)'" }
    }
    if not ($"($host).nix" | path exists) {
        error make { msg: $"($host).nix is not a deployable host here: run from the repository root" }
    }
    if (host-facts $host).deploy == "none" {
        error make { msg: $"($host) has `deploy = \"none\"`: not a deployable host" }
    }
}

# The age identity to seal, or null when the host doesn't seal one.
def age-key-for [host: string]: nothing -> any {
    if not (seals-age-key $host) {
        print $"($host) does not enable proesmans.secrets.tpmSealedAgeKey: no age identity"
        return null
    }
    host-age-key $host
}

# Whether the host has an age identity to seal.
def seals-age-key [host: string]: nothing -> bool {
    let expression = "(import ./HOST.nix { }).system.config.proesmans.secrets.tpmSealedAgeKey.enable or false" | str replace "HOST" $host
    (^nix-instantiate --eval --expr $expression | str trim) == "true"
}

# --- secret files, age identities and .sops.yaml ---

def secret-file [host: string, name: string]: nothing -> string {
    $"modules/personality/($host)/secrets/($name).yaml"
}

# Every secret file in the repository, relative to its root.
# ASSUMPTION; every file in a secrets folder is a sops file.
def secret-files []: nothing -> list<string> {
    glob $"($SECRETS_GLOB)/*" --no-dir | path relative-to $env.PWD | sort
}

# The age identity of the host, generated once: modules/personality/<host>/secrets/age-key.yaml, master key only.
# Post-quantum (ML-KEM-768 + X25519). Doesn't touch the recipients of other files, see sync-recipients.
def host-age-key [host: string]: nothing -> string {
    ensure-master
    master-secret $host "age-key" { ^rage-keygen --pq | lines | where {|line| $line starts-with "AGE-SECRET-KEY-PQ-1" } | first }
}

# Like agenix-rekey, the host configurations decide who decrypts what: a secret file that hosts read is encrypted to the
# master key and to the age identity of each of those hosts, every other file in a secrets folder to the master key only.
# Rewrites .sops.yaml and re-encrypts every secret file. Needs $env.SOPS_AGE_KEY.
def sync-recipients [readers: table<host: string, file: string>] {
    let master = master-recipient $env.SOPS_AGE_KEY
    let recipients = $readers | get host | uniq | reduce --fold {} {|host, found| $found | insert $host (host-recipient $host) }
    let rules = $readers | get file | uniq | sort | each {|file|
        let hosts = $readers | where file == $file | get host | uniq | sort
        {
            path_regex: $'^($file | str replace --all "." "\\.")$'
            key_groups: [{ age: ([$master] ++ ($hosts | each {|host| $recipients | get $host })) }]
        }
    }
    save-sops-config { keys: [$master], creation_rules: ($rules ++ [(master-only-rule $master)]) }
    for file in (secret-files) {
        # sops logs a line per file, changed or not; only a failure is worth showing.
        let reply = ^sops --config .sops.yaml updatekeys --yes $file | complete
        if $reply.exit_code != 0 {
            error make { msg: $"sops could not re-encrypt ($file) to its recipients: ($reply.stderr | str trim)" }
        }
    }
}

# The last rule of .sops.yaml: whatever no host reads is for the master key only.
def master-only-rule [master: string]: nothing -> record {
    { path_regex: '^modules/personality/[^/]+/secrets/', key_groups: [{ age: [$master] }] }
}

# The age recipient of a host that reads secrets. Needs $env.SOPS_AGE_KEY.
def host-recipient [host: string]: nothing -> string {
    let file = secret-file $host "age-key"
    if not ($file | path exists) {
        error make { msg: $"($host) reads secrets but has no age identity: enable proesmans.secrets.tpmSealedAgeKey, run `deploy-host age-key ($host)`" }
    }
    ^sops --config .sops.yaml decrypt --extract '["age-key"]' $file | str trim | ^rage-keygen -y | str trim
}

# Ask for a post-quantum age secret key (`rage-keygen --pq`). The key never appears in an error.
# --optional takes Enter as "no key": an empty string.
# REF; https://age-encryption.org/pq-warning
def prompt-master [what: string, --optional]: nothing -> string {
    let hint = if $optional { " (Enter when it is lost)" } else { "" }
    let key = input --suppress-output $"($what), AGE-SECRET-KEY-PQ-1…($hint): " | str trim
    print ""
    if $optional and ($key | is-empty) {
        return ""
    }
    if not ($key =~ '^AGE-SECRET-KEY-PQ-1[0-9A-Z]+$') {
        error make { msg: "that is not a post-quantum age secret key: one AGE-SECRET-KEY-PQ-1… line, see `rage-keygen --pq`" }
    }
    $key
}

# Encrypt a record into a new sops file by the creation rules of .sops.yaml. Captured first: a failing sops must not leave
# an empty file behind, it would count as the secret.
def save-encrypted [file: string]: record -> nothing {
    let encrypted = $in | to yaml | ^sops --config .sops.yaml encrypt --filename-override $file --input-type yaml --output-type yaml /dev/stdin
    mkdir ($file | path dirname)
    $encrypted | save $file
}

# Every secret that a host configuration reads: the reading host, the file relative to the repository root, the key (nested
# when it has slashes, as in sops-nix) and where to rotate it. One evaluation for all hosts.
def all-readers []: nothing -> table<host: string, file: string, key: string, rotate: string> {
    let hosts = deployable-hosts | each {|host| $'"($host)"' } | str join " "
    let expression = 'builtins.concatMap (host: map (secret: { inherit host; file = toString secret.sopsFile; inherit (secret) key format rotate; }) (builtins.attrValues (import (./. + "/${host}.nix") { }).system.config.sops.secrets)) [ HOSTS ]' | str replace "HOSTS" $hosts
    let readers = ^nix-instantiate --eval --strict --json --expr $expression
        | from json
        | update file { path relative-to $env.PWD }
    for secret in $readers {
        if not ($secret.file =~ '^modules/personality/[a-z][a-z0-9-]*/secrets/[A-Za-z0-9_-]+\.yaml$') {
            error make { msg: $"($secret.host) reads ($secret.file): a secret file is modules/personality/<host>/secrets/<name>.yaml, in the folder of the host that validates the value" }
        }
        if $secret.format != "yaml" or ($secret.key | is-empty) {
            error make { msg: $"($secret.host) reads ($secret.file) as ($secret.format) with key '($secret.key)': only single keys of yaml files are supported" }
        }
        if $secret.rotate == null {
            error make { msg: $"($secret.host) reads ($secret.key) from ($secret.file) without saying where to rotate it: set its `rotate`" }
        }
    }
    $readers | reject format
}

# The value of an external secret, decrypted with $env.SOPS_AGE_KEY; null when there is no file or it does not decrypt.
def current-value [secret: record]: nothing -> any {
    if not ($secret.file | path exists) {
        return null
    }
    let path = $secret.key | split row "/" | each {|part| $'["($part)"]' } | str join
    let reply = ^sops decrypt --extract $path $secret.file | complete
    if $reply.exit_code == 0 { $reply.stdout | str trim } else { null }
}

# The master recipient of .sops.yaml, which is created from the master key when it is missing.
def master-recipient [key: string]: nothing -> string {
    let recipient = $key | ^rage-keygen -y | str trim
    if not (".sops.yaml" | path exists) {
        save-sops-config { keys: [$recipient], creation_rules: [(master-only-rule $recipient)] }
        print $"Created .sops.yaml with master recipient ($recipient)"
    }
    let master = open ".sops.yaml" | get keys | first
    if $master != $recipient {
        error make { msg: $"the master recipient of .sops.yaml, ($master), does not match the key that was entered, ($recipient)" }
    }
    $master
}

# `to yaml` drops comments, so the header is written each time.
def save-sops-config [config: record] {
    ["# Managed by deploy/deploy.nu (deploy-host): `keys` holds the master recipient, the rules follow the host configurations." ($config | to yaml)]
        | str join "\n"
        | save --force ".sops.yaml"
}
