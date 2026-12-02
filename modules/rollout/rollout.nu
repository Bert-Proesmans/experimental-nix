# Rollout controller. `rollout run` walks the same linear steps top to bottom on every invocation. Each step is either
#   - "check a fact against the expected value": the work was already done, go on to the next step, or
#   - "if the fact matches, do the thing": otherwise do the work and record the fact.
# A step that has to wait (soak, approval, reboot window, host offline) or failed ends the process. Nothing here loops,
# locks or retries: the timer starts the process again and the run starts again at step 1.
#
#   rollout run               the timer calls this
#   rollout approve REV       record that the canary-tested revision is released to the fleet
#   rollout status            print the recorded state
#   rollout show-keys         public keys to put in the target configuration
#
# Runs under nushell (see build-support/write-nushell-application.nix). Like `set -e` in bash, an external command
# that exits non-zero aborts the run with an error; `try { ... }` is how a step opts out.
# $env.ROLLOUT_CONFIG and $env.STATE_DIR are provided by the Nix module (modules/rollout/default.nix).

# The state directory holds the SSH and signing private keys; keep everything created here owner-only.
umask rwx------ | ignore

# ---------------------------------------------------------------------------------------------------------------
# Settings and facts
# ---------------------------------------------------------------------------------------------------------------

# Configuration from the Nix module plus the paths derived from the state directory.
def settings []: nothing -> record {
    let state_dir = $env.STATE_DIR
    let config = open $env.ROLLOUT_CONFIG
    let ssh_key = $state_dir | path join "ssh-key"

    {
        canary: $config.canary
        self: $config.self
        fleet: $config.fleet
        repo_url: $config.repoUrl
        branch: $config.branch
        soak: ($config.soakHours * 1hr)

        state_dir: $state_dir
        ssh_key: $ssh_key
        sign_key: ($state_dir | path join "signing-key")
        repo: ($state_dir | path join "repo")
        facts: ($state_dir | path join "state")
        ssh_opts: [
            "-i" $ssh_key
            "-o" "BatchMode=yes"
            "-o" "ConnectTimeout=10"
            "-o" "StrictHostKeyChecking=accept-new"
            "-o" $"UserKnownHostsFile=($state_dir)/known_hosts"
        ]
    }
}

# A fact is one small file holding the last value a step recorded; a missing file reads as empty.
def fact [name: string]: nothing -> string {
    let file = (settings).facts | path join $name
    if ($file | path exists) { open --raw $file | str trim } else { "" }
}

def set-fact [name: string, value: string] {
    let facts = (settings).facts
    mkdir $facts
    $value | save --force ($facts | path join $name)
}

# First 8 characters of a revision, as used in messages.
def short [rev: string]: nothing -> string {
    $rev | str substring 0..<8
}

# Discord message; a failing webhook never fails the rollout.
def notify [message: string] {
    try { ^health-notify $"rollout: ($message)" }
}

# Discord message once per revision: the fact <name> holds the revision it was sent for.
def notify-once [name: string, rev: string, message: string] {
    if (fact $name) != $rev {
        set-fact $name $rev
        notify $message
    }
}

# Ends the run, the next run resumes at the same step.
def wait [message: string] {
    print $message
    exit 0
}

# Ends the run with an error.
def fail [message: string] {
    print --stderr $message
    exit 1
}

# ---------------------------------------------------------------------------------------------------------------
# Talking to hosts
# ---------------------------------------------------------------------------------------------------------------

# Run a deploy verb (status | stage <toplevel> | reboot) on a host.
def remote [host: string, verb: string, ...args: string] {
    let cfg = settings

    if $host == $cfg.self {
        # The builder is a target too, but does not ssh to itself: map the verbs to the same programs.
        match $verb {
            "status" => { ^health-status }
            "stage" => { ^sudo /run/current-system/sw/bin/deploy-stage ...$args }
            # Intentionally a no-op: the builder only reboots in its own maintenance window.
            "reboot" => { null }
            _ => { error make { msg: $"unknown deploy verb: ($verb)" } }
        }
    } else {
        # This does not run a shell command on the target. The controller key is pinned there to the forced command
        # deploy-ssh-gate (modules/deploy/ssh-gate.sh), which only accepts the verbs `status`, `stage <path>` and
        # `reboot`; anything else is denied. Add new verbs there, not here.
        ^ssh ...$cfg.ssh_opts $"deploy@($host)" $verb ...$args
    }
}

# Deploy status of a host. An offline host ends the run (it is retried by the next one).
#   {current, booted, pending, failed, blessed: string, blessed_at: int, failed_units: int, now: int}
def read-status [host: string]: nothing -> record {
    let output = try { remote $host status | collect } catch {
        wait $"($host) unreachable, retrying next run"
    }

    $output
    | lines
    | parse "{key}={value}"
    | transpose --header-row --as-record
    | update failed_units { into int }
    | update now { into int }
    | update blessed_at { if ($in | is-empty) { 0 } else { into int } }
}

# Push the closure of the revision to a host and stage it, once per revision.
def stage-once [host: string, rev: string] {
    if (fact $"staged-($host)") == $rev { return }

    let cfg = settings
    let toplevel = fact $"toplevel-($host)"

    if $host != $cfg.self {
        # nix copy splits NIX_SSHOPTS on whitespace, which is fine as none of the options contain spaces. The target
        # daemon rejects paths without a signature of the key in deploy.trustedPublicKeys (signed in build-and-sign).
        with-env { NIX_SSHOPTS: ($cfg.ssh_opts | str join " ") } {
            ^nix copy --to $"ssh-ng://deploy@($host)" $toplevel
        }
    }
    remote $host stage $toplevel
    set-fact $"staged-($host)" $rev
}

# Ends the run unless the host runs the revision; a rolled back revision is reported once and fails the run.
# Returns the status that was read.
def require-booted [host: string, rev: string]: nothing -> record {
    let toplevel = fact $"toplevel-($host)"
    let status = read-status $host

    if $status.failed == $toplevel {
        let message = $"FAILED: ($host) rolled back rev (short $rev)"
        notify-once $"failed-($host)" $rev $message
        fail $message
    }
    if $status.current != $toplevel {
        wait $"($host) has not booted rev (short $rev) yet"
    }
    $status
}

# ---------------------------------------------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------------------------------------------

# Idempotent: the keys are created once, on the first run (and kept in the state directory).
def init [] {
    let cfg = settings
    let host = sys host | get hostname
    mkdir $cfg.state_dir

    if not ($cfg.ssh_key | path exists) {
        ^ssh-keygen -q -t ed25519 -N "" -C $"rollout@($host)" -f $cfg.ssh_key
    }
    if not ($cfg.sign_key | path exists) {
        ^nix-store --generate-binary-cache-key $"($host)-rollout-1" $cfg.sign_key $"($cfg.sign_key).pub"
    }
}

# Step 1: follow the update branch. Returns the revision it points at.
def fetch-revision []: nothing -> string {
    let cfg = settings

    # Lets an ssh:// repo URL use the controller key as a read-only deploy key.
    with-env { GIT_SSH_COMMAND: $"ssh ($cfg.ssh_opts | str join ' ')" } {
        if not ($cfg.repo | path join ".git" | path exists) {
            ^git clone --quiet --no-checkout $cfg.repo_url $cfg.repo
        }
        ^git -C $cfg.repo fetch --quiet origin $cfg.branch
    }
    ^git -C $cfg.repo rev-parse FETCH_HEAD | str trim
}

# Build one host; the build log is kept in the state directory. Returns the system closure.
def build-host [host: string, rev: string]: nothing -> string {
    let cfg = settings
    let log = $cfg.state_dir | path join $"build-($host).log"
    let results = $cfg.state_dir | path join "results"
    mkdir $results

    let toplevel = try {
        ^nix-build ($cfg.repo | path join "ci.nix") -A $host -o ($results | path join $host) e> $log | str trim
    } catch {
        let message = $"FAILED: building ($host) at rev (short $rev), see ($log)"
        notify-once "build-failed" $rev $message
        fail $message
    }
    set-fact $"toplevel-($host)" $toplevel
    $toplevel
}

# Step 2: build and sign every host.
def build-and-sign [rev: string] {
    if (fact "built-rev") == $rev { return }

    let cfg = settings
    ^git -C $cfg.repo checkout --quiet --force --detach $rev

    let hosts = [$cfg.canary ...$cfg.fleet $cfg.self]
    let toplevels = $hosts | each {|host| build-host $host $rev }

    # Targets only accept signed closures. Signing needs a trusted nix user, see modules/rollout/default.nix.
    ^nix store sign --recursive --key-file $cfg.sign_key ...$toplevels
    set-fact "built-rev" $rev
    notify $"built rev (short $rev)"
}

# Step 3: canary. Stage and reboot right away. Only reached once per revision, so a reboot is not repeated every run.
def deploy-canary [rev: string] {
    let cfg = settings
    if (fact $"staged-($cfg.canary)") == $rev { return }

    stage-once $cfg.canary $rev
    # The connection may drop as the host goes down; the next steps verify the outcome through status.
    try { remote $cfg.canary reboot }
    notify $"rev (short $rev) staged on canary ($cfg.canary), rebooting it"
}

# Step 4: soak. The canary must run the revision, passed its gate (blessed marker names the running system),
# have no failed units now, and have been healthy since the gate passed for at least the soak time.
def wait-for-soak [rev: string] {
    let cfg = settings
    let status = require-booted $cfg.canary $rev

    let passed_gate = $status.blessed == $status.current
    let no_failed_units = $status.failed_units == 0
    let healthy_for = ($status.now - $status.blessed_at) * 1sec
    let soaked = $healthy_for >= $cfg.soak

    if not ($passed_gate and $no_failed_units and $soaked) {
        wait $"canary ($cfg.canary) is soaking"
    }
}

# Step 5: approval by the operator.
def wait-for-approval [rev: string] {
    if (fact "approved-rev") == $rev { return }

    let cfg = settings
    let soak_hours = $cfg.soak / 1hr | into int
    notify-once "approval-notified" $rev $"canary ($cfg.canary) healthy for ($soak_hours)h on rev (short $rev). Approve: sudo -u rollout rollout approve (short $rev)"
    wait $"waiting for approval of rev (short $rev)"
}

# Step 6: fleet. Stage everywhere; every host reboots in its own maintenance window.
def deploy-fleet [rev: string] {
    let cfg = settings
    for host in $cfg.fleet { stage-once $host $rev }
    for host in $cfg.fleet { require-booted $host $rev | ignore }
}

# Step 7: this host last, also in its maintenance window.
def deploy-self [rev: string] {
    let cfg = settings
    stage-once $cfg.self $rev
    require-booted $cfg.self $rev | ignore
}

# Step 8: done.
def finish [rev: string] {
    if (fact "done-rev") == $rev { return }

    set-fact "done-rev" $rev
    notify $"rev (short $rev) runs on all hosts; merge the update PR"
}

# ---------------------------------------------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------------------------------------------

# Walk the steps once.
def "main run" [] {
    init
    let rev = fetch-revision
    build-and-sign $rev
    deploy-canary $rev
    wait-for-soak $rev
    wait-for-approval $rev
    deploy-fleet $rev
    deploy-self $rev
    finish $rev
}

# Record that the revision that was built last is released to the fleet. REV is a prefix of that revision, so an
# approval of an older notification cannot release a newer one. The approval only counts for the revision run fetches:
# when the branch moved on in the meantime, it does not apply to the new revision.
def "main approve" [rev: string] {
    let built = fact "built-rev"

    if ($rev | is-empty) or not ($built | str starts-with $rev) {
        fail $"built revision is ($built)"
    }
    set-fact "approved-rev" $built
}

# Print the recorded state, one row per fact.
def "main status" [] {
    let facts = (settings).facts
    if not ($facts | path exists) { return [] }

    ls $facts | each {|file|
        { fact: ($file.name | path basename), value: (open --raw $file.name | str trim) }
    }
}

# Public keys to put in the target configuration.
def "main show-keys" [] {
    let cfg = settings
    let quoted = {|file| $"\"(open --raw $file | str trim)\"" }

    print "# deploy.controllerKeys"
    print (do $quoted $"($cfg.ssh_key).pub")
    print "# deploy.trustedPublicKeys"
    print (do $quoted $"($cfg.sign_key).pub")
}

def main [] {
    fail (help main)
}
