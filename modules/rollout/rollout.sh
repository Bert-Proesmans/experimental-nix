# Rollout controller. `rollout run` walks the same steps top to bottom on every invocation; each step records
# a small fact in $STATE_DIR/state/ and skips its work when that fact already matches the revision. A step that has to
# wait (soak, approval, reboot window, host offline) ends the run quietly; the next timer run resumes at the same step.
#
#   rollout run               the timer calls this
#   rollout approve [REV]     release the canary-tested revision to the fleet
#   rollout status            print the recorded state
#   rollout show-keys         public keys to put in the target configuration
# The state directory holds the SSH and signing private keys; keep everything created here owner-only.
umask 077

cfg() { jq -r "$1" "$ROLLOUT_CONFIG"; }
CANARY=$(cfg .canary)
SELF=$(cfg .self)
SOAK=$(($(cfg .soakHours) * 3600))
REPO_URL=$(cfg .repoUrl)
BRANCH=$(cfg .branch)
mapfile -t FLEET < <(cfg '.fleet[]')

SSH_KEY="$STATE_DIR/ssh-key"
SIGN_KEY="$STATE_DIR/signing-key"
REPO="$STATE_DIR/repo"
FACTS="$STATE_DIR/state"
SSH_OPTS=(-i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=$STATE_DIR/known_hosts")
# Lets an ssh:// repo URL use the controller key as a read-only deploy key.
export GIT_SSH_COMMAND="ssh ${SSH_OPTS[*]}"

mkdir -p "$FACTS"
# A fact is one small file holding the last value a step recorded; a missing file reads as empty.
fact() { cat "$FACTS/$1" 2>/dev/null || true; }
set_fact() { printf '%s\n' "$2" > "$FACTS/$1"; }

# Discord message at most once per <seconds> for the same <tag>; the tag's file holds the timestamp of the last one.
notify_every() { # notify_every <tag> <seconds> <message...>
  local tag=$1 every=$2 last now
  shift 2
  now=$(date +%s)
  last=$(fact "notified-$tag")
  if [ $((now - ${last:-0})) -ge "$every" ]; then
    set_fact "notified-$tag" "$now"
    deploy-notify "rollout: $*" || true
  else
    echo "$*"
  fi
}

# Run a deploy verb (status | stage <toplevel> | reboot) on a host.
remote() { # remote <host> <verb> [arg]
  if [ "$1" = "$SELF" ]; then
    # The builder is a target too, but does not ssh to itself: map the verbs to the same programs.
    # `reboot` is intentionally absent, the builder only reboots in its own maintenance window.
    case $2 in
      status) deploy-status ;;
      stage) sudo /run/current-system/sw/bin/deploy-stage "$3" ;;
    esac
  else
    # This does not run a shell command on the target. The controller key is pinned there to the forced command
    # deploy-ssh-gate (modules/deploy/ssh-gate.sh), which only accepts the verbs `status`, `stage <path>` and
    # `reboot`; anything else is denied. Add new verbs there, not here.
    ssh "${SSH_OPTS[@]}" "deploy@$1" "${@:2}"
  fi
}

# Push the closure of the revision to a host and stage it, once per revision.
stage_once() { # stage_once <host>
  local host=$1 top
  top=$(fact "toplevel-$host")
  if [ "$(fact "staged-$host")" != "$REV" ]; then
    if [ "$host" != "$SELF" ]; then
      # nix copy splits NIX_SSHOPTS on whitespace, which is fine as none of the options contain spaces. The target
      # daemon rejects paths without a signature of the key in deploy.trustedPublicKeys (signed in step 2).
      NIX_SSHOPTS="${SSH_OPTS[*]}" nix copy --to "ssh-ng://deploy@$host" "$top"
    fi
    remote "$host" stage "$top"
    set_fact "staged-$host" "$REV"
  fi
}

# Read the deploy status of a host into OUT; an offline host ends the run (it is retried by the next one).
read_status() { # read_status <host>
  OUT=$(remote "$1" status) || {
    echo "$1 unreachable, retrying next run"
    exit 0
  }
}
# Value of a key=value line of the last read_status.
field() { sed -n "s/^$1=//p" <<< "$OUT"; }

# Ends the run unless the host runs the revision; a rolled back revision is reported and ends the run with an error.
require_booted() { # require_booted <host>
  local host=$1 top
  top=$(fact "toplevel-$host")
  read_status "$host"
  if [ "$(field failed)" = "$top" ]; then
    notify_every "failed-$REV-$host" 86400 "FAILED: $host rolled back rev ${REV:0:8}"
    exit 1
  fi
  if [ "$(field current)" != "$top" ]; then
    echo "$host has not booted rev ${REV:0:8} yet"
    exit 0
  fi
}

# Idempotent: the keys are created once, on the first run (and kept in the state directory).
init() {
  [ -e "$SSH_KEY" ] || ssh-keygen -q -t ed25519 -N '' -C "rollout@$(hostname)" -f "$SSH_KEY"
  [ -e "$SIGN_KEY" ] || nix-store --generate-binary-cache-key "$(hostname)-rollout-1" "$SIGN_KEY" "$SIGN_KEY.pub"
}

run() {
  local host top tops=()
  # 1. Follow the update branch.
  [ -d "$REPO/.git" ] || git clone --quiet --no-checkout "$REPO_URL" "$REPO"
  git -C "$REPO" fetch --quiet origin "$BRANCH"
  REV=$(git -C "$REPO" rev-parse FETCH_HEAD)

  # 2. Build and sign every host.
  if [ "$(fact built-rev)" != "$REV" ]; then
    git -C "$REPO" checkout --quiet --force --detach "$REV"
    for host in "$CANARY" "${FLEET[@]}" "$SELF"; do
      if ! top=$(nix-build "$REPO/ci.nix" -A "$host" -o "$STATE_DIR/results/$host" 2> "$STATE_DIR/build-$host.log"); then
        notify_every "build-$REV" 86400 "FAILED: building $host at rev ${REV:0:8}, see $STATE_DIR/build-$host.log"
        exit 1
      fi
      set_fact "toplevel-$host" "$top"
      tops+=("$top")
    done
    # Targets only accept signed closures. Signing needs a trusted nix user, see modules/rollout/default.nix.
    nix store sign --recursive --key-file "$SIGN_KEY" "${tops[@]}"
    set_fact built-rev "$REV"
    deploy-notify "rollout: built rev ${REV:0:8}" || true
  fi

  # 3. Canary: stage and reboot right away. Only reached once per revision, so a reboot is not repeated every run.
  if [ "$(fact "staged-$CANARY")" != "$REV" ]; then
    stage_once "$CANARY"
    # The connection may drop as the host goes down; the next steps verify the outcome through status.
    remote "$CANARY" reboot || true
    deploy-notify "rollout: rev ${REV:0:8} staged on canary $CANARY, rebooting it" || true
  fi

  # 4. Soak: the canary must run the revision, passed its gate (blessed marker names the running system),
  #    have no failed units now, and have been healthy since the gate passed for at least the soak time.
  require_booted "$CANARY"
  if [ "$(field blessed)" != "$(field current)" ] || [ "$(field failed_units)" != 0 ] \
    || [ $(($(field now) - $(field blessed_at))) -lt "$SOAK" ]; then
    echo "canary $CANARY is soaking"
    exit 0
  fi

  # 5. Approval by the operator.
  if [ "$(fact approved-rev)" != "$REV" ]; then
    notify_every "approval-$REV" 86400 "canary $CANARY healthy for $((SOAK / 3600))h on rev ${REV:0:8}. Approve: sudo -u rollout rollout approve ${REV:0:8}"
    exit 0
  fi

  # 6. Fleet: stage; every host reboots in its own maintenance window.
  for host in "${FLEET[@]}"; do
    stage_once "$host"
  done
  for host in "${FLEET[@]}"; do
    require_booted "$host"
  done

  # 7. This host last, also in its maintenance window.
  stage_once "$SELF"
  require_booted "$SELF"

  # 8. Done.
  if [ "$(fact done-rev)" != "$REV" ]; then
    set_fact done-rev "$REV"
    deploy-notify "rollout: rev ${REV:0:8} runs on all hosts; merge the update PR" || true
  fi
}

# Releases the revision that was built last. Needs the prefix of that revision as argument, so an approval of an
# older notification cannot release a newer revision.
approve() {
  local want=${1:?usage: rollout approve REV} built
  built=$(fact built-rev)
  case "$built" in
    "$want"*) ;;
    *)
      echo "built revision is $built" >&2
      exit 1
      ;;
  esac
  set_fact approved-rev "$built"
  # run fetches again: when the branch moved on in the meantime the approval does not apply to the new revision.
  run
}

case "${1:-}" in
  show-keys)
    echo "# deploy.controllerKeys"
    echo "\"$(cat "$SSH_KEY.pub")\""
    echo "# deploy.trustedPublicKeys"
    echo "\"$(cat "$SIGN_KEY.pub")\""
    ;;
  status)
    # file:value for every recorded fact
    grep -r . "$FACTS"
    ;;
  run | approve)
    init
    # One command at a time: a timer run and `approve` must not stage the same host twice. Fd 9 holds the lock
    # until the script exits.
    exec 9> "$STATE_DIR/lock"
    flock --nonblock 9 || {
      echo "another rollout command is running" >&2
      exit 1
    }
    "$1" "${@:2}"
    ;;
  *)
    echo "usage: rollout run | approve REV | status | show-keys" >&2
    exit 2
    ;;
esac
