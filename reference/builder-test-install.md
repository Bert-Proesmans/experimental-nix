# Test install of builder on a bootstrap VM

This was done on 2026-12-15 from nous, with the repo at `/srv/projects/experimental-nix`. It installs `builder.nix` with `maintainers/deploy.nu` on a VM booted from the bootstrap ISO, using throwaway keys, and then checks the running host. Every step runs without a person at the keyboard, so an agent can repeat it.

The real master key is not involved. Everything below is encrypted to a throwaway master key, which is gone once the tmpfs is cleared. Before a real deploy, follow "Cleanup".

## Prerequisites

- **The VM:**
  - Booted from the bootstrap ISO. The password of the `nixos` user was set to `1234` on its console.
  - It answers as `bootstrap.local` over mDNS. Check with `getent hosts bootstrap.local` or `resolvectl query bootstrap.local`.
  - Check that it is the machine you mean. Its MAC address should match `modules/personality/builder/discovered.json` (`nics.eth0.mac`).
- **A vTPM in the VM:** builder has `tpm = true` in `facts.nix`, so `deploy.nu` refuses an installer without `/dev/tpmrm0`.
- **The operator machine:**
  - `nix` with the `nix-command` and `flakes` features, and a `nixpkgs` registry entry. The shebang of `deploy.nu` pulls nushell, rage, openssh and nixos-anywhere through it.
  - `XDG_RUNTIME_DIR` on a tmpfs (`/run/user/<uid>`). Otherwise `deploy.nu` stops at an interactive y/N question.
- **The disk:** disko targets `/dev/sda`.
  - ASSUMPTION; the install disk is the first disk the installer finds.
  - The VM used here had a second 100 GB disk (an old `disk-zfs-zfs` partition). After the reboot, the 16 GB install disk showed up as `/dev/sdb`. The install still landed on the right disk because the installer found the disks in another order. Check `lsblk` on the installer before you install when the VM has more than one disk.

## 1. Throwaway keys

```sh
E=$XDG_RUNTIME_DIR/ephemeral-deploy
mkdir -p -m 0700 "$E" && cd "$E"
nix shell nixpkgs#rage nixpkgs#openssh -c sh -c '
  rage-keygen -o master.key 2>/dev/null
  rage-keygen -y master.key > master.pub
  ssh-keygen -q -t ed25519 -N "" -C "ephemeral inspection" -f inspect'
# deploy.nu reads the master key as one line: only the AGE-SECRET-KEY line, without the "# created" comments.
grep '^AGE-SECRET-KEY' master.key > master.secret
chmod 0400 master.key master.secret inspect
```

- **`master.pub`:** goes into `modules/secrets/master.recipients`. Write the exact header that `deploy.nu` writes (`MASTER_PUBLIC_KEYS_HEADER`):

  ```sh
  cd /srv/projects/experimental-nix
  printf '%s\n%s\n' "# Managed by maintainers/deploy.nu: the master public keys. The host private keys (modules/personality/*/secrets/host-key.age) are encrypted to exactly these." \
    "$(cat "$E/master.pub")" > modules/secrets/master.recipients
  ```

- **`inspect.pub`:** add it to `users.users.bert-proesmans.openssh.authorizedKeys.keys` in `modules/personality/common.nix`, marked as throwaway. It opens the normal login.

## 2. Prompt driver and placeholder editor

`deploy.nu` asks for the master key through nushell `input --suppress-output`. `ssh-copy-id` asks for the password of the installer. Both read from a tty, so this script runs `deploy.nu` in a pty and answers both.

GOTCHA; `input` reads the terminal raw and only takes the line on a carriage return (`\r`). With `\n` it waits forever.

`$E/drive.py`:

```python
# Runs argv in a pty and answers prompts: pairs of (regex, file-with-answer or literal) from DRIVE_ANSWERS (json).
import json, os, pty, re, select, sys
answers = [(re.compile(p.encode()), a) for p, a in json.loads(os.environ["DRIVE_ANSWERS"])]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
buf = b""
while True:
    try:
        r, _, _ = select.select([fd], [], [], 1)
    except InterruptedError:
        continue
    if not r:
        continue
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    sys.stdout.buffer.write(data); sys.stdout.flush()
    buf = (buf + data)[-4096:]
    for rx, ans in answers:
        if rx.search(buf):
            val = open(ans[5:]).read().strip() if ans.startswith("file:") else ans
            os.write(fd, val.encode() + b"\r")
            buf = b""
            break
_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status))
```

`$E/editor` stands in for `$EDITOR` in `edit-secret` and writes a placeholder value into the buffer it is given (chmod 0700):

```sh
#!/bin/sh
printf 'https://discord.com/api/webhooks/0/ephemeral-%s\n' "$(basename "$1")" > "$1"
```

With these placeholders notify-drain cannot post to Discord. Use real webhook URLs when the test needs notifications.

## 3. Build check

Run this before touching the VM. `deploy.nu install` builds the disko script and the toplevel itself as well.

```sh
nix-instantiate ci.nix >/dev/null
nix-build builder.nix -A system.config.system.build.toplevel --no-out-link
```

## 4. Secrets

`install` refuses to start while a declared secret (`proesmans.secrets.*`) has no `.age` file. Builder declares `discord-log-webhook` and `discord-alert-webhook`.

```sh
cd /srv/projects/experimental-nix
export EDITOR=$E/editor
export DRIVE_ANSWERS="[[\"master private key: \", \"file:$E/master.secret\"]]"
for s in discord-log-webhook discord-alert-webhook; do
  timeout 120 python3 "$E/drive.py" ./maintainers/deploy.nu edit-secret builder "$s"
done
```

- The first run makes the host key pair (`secrets/host-key.{age,recipient}`). That needs only `master.recipients`, so no master key prompt.
- The second run decrypts the host key and so asks for the master key, which the driver answers.

## 5. Install

```sh
export DRIVE_ANSWERS="[[\"master private key: \", \"file:$E/master.secret\"], [\"[Pp]assword: \", \"1234\"]]"
timeout 3600 python3 "$E/drive.py" ./maintainers/deploy.nu install builder nixos@bootstrap.local 2>&1 | tee "$E/install.log"
```

The run took about 75s, with the closure already built. It ends with `### Done! ###` after the reboot phase. Along the way it prints these lines, in order:

- `Recorded the sshd host keys of builder`
- `Stored discord-alert-webhook on builder` and `Stored discord-log-webhook on builder`
- `Recorded the hardware of builder`

These messages are harmless:

- nixos-anywhere's `Warning: Identity file … not accessible` and `All keys were skipped because they already exist`. The login key comes from deploy.nu's `installer-session`.
- `Credential secret file … is not located on encrypted media`: builder's disk is not encrypted.

`discovered.json` now holds the sshd host keys, which pin every later session.

## 6. Validate

```sh
E=$XDG_RUNTIME_DIR/ephemeral-deploy
cd /srv/projects/experimental-nix
jq -r '.sshHostPublicKeys[]' modules/personality/builder/discovered.json | sed 's/^/builder.local /' > "$E/known_hosts"
S="ssh -i $E/inspect -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile=$E/known_hosts -o StrictHostKeyChecking=yes -o ConnectTimeout=5 bert-proesmans@builder.local"
for i in $(seq 1 40); do $S true 2>/dev/null && break; sleep 5; done
```

| Check | Command | Expected |
|---|---|---|
| Host keys match the recorded ones | the `$S` login itself | it succeeds with `StrictHostKeyChecking=yes` |
| Runs the configuration in the repo | `$S readlink /run/current-system` vs `nix-build builder.nix -A system.config.system.build.toplevel --no-out-link` | the same store path |
| Boot is healthy | `$S 'systemctl is-system-running --wait; systemctl --failed --no-legend'` | `running`, no failed units |
| Services are up | `$S systemctl is-active sshd notify-drain build-next.timer` | `active` three times |
| Credentials were delivered | `$S sudo ls -l /var/lib/credstore.encrypted` | both webhook files, root 0600 |
| TPM is present (credentials are sealed `host+tpm2`) | `$S ls /dev/tpmrm0` | the path is printed |
| Disk layout | `$S lsblk -o NAME,SIZE,TYPE,PARTLABEL,MOUNTPOINTS` | `disk-main-{ESP,root,swap,nix}` on `/boot`, `/`, swap, `/nix` |

All rows held on 2026-12-15. The store path was `9z64fjx3…-nixos-system-builder-26.11.2553.58ac2f0e900f`.

## Cleanup

- **Before a real deploy:**
  1. Run `./maintainers/deploy.nu reset-all-secrets` with the real master key. It replaces `master.recipients` and every host key pair.
  2. Set the real webhooks with `edit-secret builder …`.
  3. Then install again.
- **The inspection key:** remove the `ephemeral inspection` line from `common.nix` once inspection is done.
- **The throwaway keys:** `rm -rf "$XDG_RUNTIME_DIR/ephemeral-deploy"`. A reboot or logout of nous also clears the tmpfs.
- **What not to commit:** the throwaway `master.recipients`, `modules/personality/builder/secrets/` and the `discovered.json` changes have no use beyond the test VM. Throw them away with git (`git restore` / `git clean`) unless the VM stays builder.
