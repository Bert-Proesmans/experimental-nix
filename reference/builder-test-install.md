# Test install of builder on a bootstrap VM

First done on 2026-12-15 and repeated on 2026-12-21, 2026-12-22, 2026-12-25 and 2026-12-26, from nous with the repo at `/srv/projects/experimental-nix`. The procedure installs `builder.nix` with `maintainers/deploy.nu` on a VM booted from the bootstrap ISO, using throwaway keys. It then updates the running host with `maintainers/update.nu`, from builder itself and pushed from nous, reboots it, and checks it after each step. Every step runs without a person at the keyboard, so an agent can repeat it.

NOTE; The run of 2026-12-26 is the first one with the secrets in the system of the host. The earlier runs stored them on the host with `push-secrets`, which is gone; the rows about secrets only hold for the last run.

NOTE; After the last run, the code moved the decrypted secrets to `/run/keys`, renumbered the steps of `install`, put the time into the name of the signing key, and dropped the pre-switch checks of a push. The affected lines and rows below follow the code; no run on the VM has confirmed them yet.

NOTE; On 2026-12-28 systemd units replaced `notify-drain`, the service that sent the messages to Discord: `notify-log@` and `notify-alert@` start when a service succeeds or fails (`modules/notify`). The scripts of the boot health gate became systemd units too (`modules/health`), and `update.nu push` dropped its `HostKeyAlias`. Since the same day `update.nu push` signs the system, and the nix daemon of builder signs nothing. The steps below follow that code as well, equally unconfirmed. The results of the past runs are of the older design.

The real master key is not involved. Everything below is encrypted to a throwaway master key, which is gone once the tmpfs is cleared. All changes go into a separate git worktree, so the real `master.recipients` and the real host key pairs in the repository stay untouched.

## Prerequisites

- **The VM:**
  - Booted from the bootstrap ISO. The password of the `nixos` user was set to `1234` on its console.
  - It answers as `bootstrap.local` over mDNS. Check with `getent hosts bootstrap.local` or `resolvectl query bootstrap.local`.
  - Check that it is the machine you mean, because the install wipes its disk. The MAC does not tell: on 2026-12-25 the test VM had the one of `nics.eth0.mac` in `modules/personality/builder/discovered.json`. Mount its root partition with `-o ro,noload` and compare `etc/ssh/ssh_host_ed25519_key.pub` with `sshHostPublicKeys` in that file: the same key is the real builder, stop there. A swap partition of 2 GiB comes from an earlier test (see "Smaller VM").
  - Read its resources before you change the config (see "Smaller VM"):

    ```sh
    nix shell nixpkgs#sshpass -c sshpass -p 1234 ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      nixos@bootstrap.local 'nproc; free -m; lsblk -o NAME,SIZE,TYPE; ls /dev/tpmrm0; ip -br link'
    ```
  - WARN; Do not test its memory by filling it. With Dynamic Memory on, Hyper-V shrinks the idle installer from 4 GiB to about 660 MiB and gives nothing back within a minute. On 2026-12-26 a 380 MiB file in `/tmp` hung the VM until it rebooted.
  - An ISO from before the zram swap of the bootstrap host has no swap. Give it some right before the install:

    ```sh
    sudo modprobe zram && sudo zramctl --size 2G /dev/zram0 && sudo mkswap /dev/zram0 && sudo swapon /dev/zram0
    ```

- **A vTPM in the VM:** builder has `tpm = true` in `facts.nix`, so `deploy.nu` refuses an installer without `/dev/tpmrm0`.
- **The operator machine:**
  - `nix` with the `nix-command` and `flakes` features, and a `nixpkgs` registry entry. The shebangs of `deploy.nu` and `update.nu` pull their tools through it.
  - `XDG_RUNTIME_DIR` on a tmpfs (`/run/user/<uid>`). Otherwise `deploy.nu` stops at an interactive y/N question.
- **The disk:** disko targets `/dev/sda`.
  - ASSUMPTION; the install disk is the first disk the installer finds.
  - The VM of 2026-12-15 had a second 100 GB disk (an old `disk-zfs-zfs` partition). After the reboot, the 16 GB install disk showed up as `/dev/sdb`. The install still landed on the right disk because the installer found the disks in another order. Check `lsblk` on the installer before you install when the VM has more than one disk.
- **nested VM tests:** not needed; nothing here runs a NixOS VM test.

## 1. Throwaway worktree and keys

The repository holds the real master public key and host key pairs, and a throwaway master key cannot decrypt those. Work in a detached worktree:

```sh
cd /srv/projects/experimental-nix
W=/srv/projects/experimental-nix-testdeploy
git worktree add --detach "$W" HEAD

E=$XDG_RUNTIME_DIR/ephemeral-deploy
mkdir -p -m 0700 "$E" && cd "$E"
nix shell nixpkgs#rage nixpkgs#openssh -c sh -c '
  rage-keygen -o master.key 2>/dev/null
  rage-keygen -y master.key > master.pub
  ssh-keygen -q -t ed25519 -N "" -C "ephemeral inspection" -f inspect'
# The throwaway passphrase of the master private key file; deploy.nu only ever asks for that passphrase.
head -c 24 /dev/urandom | base64 > master.passphrase
chmod 0400 master.key master.passphrase inspect
```

In the worktree:

- **`master.pub`:** goes into `modules/secrets/master.recipients`, below the header that `deploy.nu` writes (`MASTER_PUBLIC_KEYS_HEADER`):

  ```sh
  cd "$W"
  printf '%s\n%s\n' "$(sed -n 's/^const MASTER_PUBLIC_KEYS_HEADER = "\(.*\)"$/\1/p' maintainers/deploy.nu)" \
    "$(cat "$E/master.pub")" > modules/secrets/master.recipients
  ```

- **The host key pair of builder:** remove it, so `deploy.nu` makes a new one encrypted to the throwaway master key. The real one stays in the main worktree.

  ```sh
  rm modules/personality/builder/secrets/host-key.age modules/personality/builder/secrets/host-key.recipient
  ```

- **`inspect.pub`:** add it to `users.users.bert-proesmans.openssh.authorizedKeys.keys` in `modules/personality/common.nix`, marked as throwaway. It opens the normal login.
- **A test signer for the push from nous:** make a key pair, and add the content of `sign.pub` as a string to `publicKeys` in `modules/binary-cache/default.nix`, marked as throwaway. builder has to trust it from the install on. builder's own key does not do: `boot-system` boots nothing that only builder itself signed.

  ```sh
  nix key generate-secret --key-name nous-test-1 > "$E/sign.key"
  nix key convert-secret-to-public < "$E/sign.key" > "$E/sign.pub"
  ```

## 2. Smaller VM

`filesystems.nix` sizes the swap partition from the RAM of builder (`ram`, 16 GiB): the full zswap pool at 2:1. On a smaller VM, set `ram` to the RAM of the VM, and update the comment in `hardware-configuration.nix` to match. With 4 GiB the swap partition is 2 GiB.

```nix
ram = 4 * 1024; # MiB, hardware-configuration.nix; TEST VM (production: 16 * 1024)
```

With Dynamic Memory on, the VM can hold far less RAM than it booted with, so fit the rest of builder as well. This module, imported by `modules/personality/builder/default.nix` in the worktree, did on 2026-12-26:

```nix
# THROWAWAY; fits builder to the test VM. Never commit.
{ lib, ... }:
{
  # Room to evaluate a system while Hyper-V holds the RAM back.
  disko.devices.disk.main.content.partitions.swap.size = lib.mkForce "4G";
  # systemd-oomd kills a whole ssh session that stalls on memory for 20s.
  systemd.oomd.enableUserSlices = lib.mkForce false;
  # Absolute, because systemd resolves a percentage against the RAM the VM holds at that moment.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "1500M";
    MemoryMax = "2G";
  };
  systemd.services.build-next.serviceConfig = {
    MemoryHigh = lib.mkForce "1G";
    MemoryMax = lib.mkForce "1500M";
  };
  # The timer stays active, but does not evaluate every host during the test.
  systemd.services.build-next.startAt = lib.mkForce "yearly";
  nix.settings.max-jobs = 1;
  nix.settings.cores = 2;
}
```

NOTE; The VM kept its 4 GiB during that run and never swapped, so it did not show which of these settings are needed.

The root partition takes 8G and the nix partition gets the rest of the disk.

## 3. Prompt driver and placeholder editor

`deploy.nu` opens the master private key file with `rage`, which asks for its passphrase. `ssh-copy-id` asks for the password of the installer. Both read from a tty, so this script runs `deploy.nu` in a pty and answers both.

GOTCHA; a tty in raw mode only takes the line on a carriage return (`\r`). With `\n` it waits forever.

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

`$E/editor` stands in for `$EDITOR` in `edit-secret` and writes a placeholder value into the buffer it is given (chmod 0700). The buffer is named after the secret.

```sh
#!/bin/sh
printf 'https://discord.com/api/webhooks/0/ephemeral-%s\n' "$(basename "$1")" > "$1"
```

- **The webhooks:** Discord refuses messages to these placeholders. `notify-log@` and `notify-alert@` then end without a failure, with the answer of Discord in their journal. Use real webhook URLs when the test needs notifications.
- **`nix-signing-key`:** not edited; it is a generated secret (`generate = "nix-signing-key"`), which `install` makes. `edit-secret` refuses it.

Encrypt the throwaway master private key with its passphrase, which rage asks for twice, and point `deploy.nu` at it:

```sh
cd "$E"
DRIVE_ANSWERS="[[\"passphrase.*: \", \"file:$E/master.passphrase\"]]" \
  nix shell nixpkgs#rage -c python3 "$E/drive.py" rage --passphrase --output master.key.age master.key
rm -f master.key
export DEPLOY_MASTER_PRIVATE_KEY_FILE=$E/master.key.age
```

## 4. Build check

Run this before touching the VM. `deploy.nu install` builds the disko script and the toplevel itself as well.

```sh
cd "$W"
nix-build builder.nix -A system.config.system.build.toplevel --no-out-link
```

Before "Secrets" this must fail with `builder declares the secret discord-alert-webhook, which has no value`; after it, it builds. nous has too little free memory to evaluate all of `ci.nix` at once.

## 5. Secrets

The build of builder fails while a declared secret has no `.age` file; evaluation only warns. Builder declares `discord-log-webhook` and `discord-alert-webhook`, which `edit-secret` makes; `install` generates `nix-signing-key` itself, before it builds.

```sh
cd "$W"
export EDITOR=$E/editor
export DRIVE_ANSWERS="[[\"Type passphrase: \", \"file:$E/master.passphrase\"]]"
for s in discord-log-webhook discord-alert-webhook; do
  timeout 120 python3 "$E/drive.py" ./maintainers/deploy.nu edit-secret builder "$s"
done
```

- The first run makes the host key pair (`secrets/host-key.{age,recipient}`).
- Neither run asks for the passphrase of the master private key file. A new value needs only the public keys; editing an existing one asks.
- `deploy.nu generate-secrets builder` would make `nix-signing-key` now; the install does the same.

## 6. Install

```sh
export DRIVE_ANSWERS="[[\"Type passphrase: \", \"file:$E/master.passphrase\"], [\"[Pp]assword: \", \"1234\"]]"
timeout 3600 python3 "$E/drive.py" ./maintainers/deploy.nu install builder nixos@bootstrap.local > "$E/install.log" 2>&1
tail -40 "$E/install.log"
```

The run took 65 to 76s, with the closure already built. Of nixos-anywhere only the step headings show, as `  nixos-anywhere: <step>`; its full output goes to a log in the run directory, and its last 25 lines print when it fails.

Along the way it prints these lines, in order:

- `Generated nix-signing-key of builder: commit modules/personality/builder/secrets and modules/personality/builder/discovered.json`, while it prepares the missing keys locally. The signing key is named `builder-<YYYYMMDDhhmmss>`, after the time it was made.
- `Installing builder with machine-id <id>`, in step `[3]`.
- `Recorded the sshd host keys of builder`, `Stored the host private key on builder` and `Recorded the hardware of builder`, in step `[4]`.
- `[5] Rebooting into builder`, ending with `  nixos-anywhere: Done!`.

nixos-anywhere's `Warning: Identity file … not accessible` and `All keys were skipped because they already exist` are harmless; they show with its log, when it fails. The login key comes from deploy.nu's `installer-session`.

`discovered.json` now holds the sshd host keys, which pin every later session, and `secretPublicKeys.nix-signing-key`, the public key of the signing key. No `.pub` file is written. Every host's `modules/binary-cache` trusts that fact, builder included, so the system `install` built already trusts its own signing key.

## 7. Validate the install

```sh
cd "$W"
jq -r '.sshHostPublicKeys[]' modules/personality/builder/discovered.json | sed 's/^/builder.local /' > "$E/known_hosts"
S="ssh -i $E/inspect -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile=$E/known_hosts -o StrictHostKeyChecking=yes -o ConnectTimeout=5 -o ServerAliveInterval=3 bert-proesmans@builder.local"
for i in $(seq 1 60); do $S true 2>/dev/null && break; sleep 5; done
```

| Check | Command | Expected |
|---|---|---|
| Host keys match the recorded ones | the `$S` login itself | it succeeds with `StrictHostKeyChecking=yes` |
| Runs the installed configuration | `$S readlink /run/current-system` | the store path that `install` built (see below) |
| Boot is healthy | `$S 'systemctl is-system-running --wait; systemctl --failed --no-legend'` | `running`, no failed units |
| Services are up | `$S systemctl is-active sshd build-next.timer nix-daemon` | `active` three times |
| The boot passed the health gate | `$S 'systemctl is-active boot-complete.target; sudo ls /boot/loader/entries'` | `active`; the entry of the booted generation has no `+<tries>` in its name |
| The host private key was stored, sealed | `$S 'sudo ls -l /var/lib/secrets; sudo grep -c -a AGE-SECRET /var/lib/secrets/host-key'` | `host-key`, root 0400; `0` |
| The secrets decrypted | `$S 'sudo ls -l /run/keys; findmnt /run/keys'` | the three secrets, root 0600, on a ramfs |
| They decrypted before the services | `$S systemctl show secret-nix-signing-key sysinit.target -p Id -p ActiveEnterTimestampMonotonic` | the secret first (3.2s and 4.0s on 2026-12-26) |
| Machine-id | `$S cat /etc/machine-id` | the id of `Installing builder with machine-id` in the install log |
| TPM is present (the host private key is sealed to it) | `$S ls /dev/tpmrm0` | the path is printed |
| Disk layout | `$S lsblk -o NAME,SIZE,TYPE,PARTLABEL,MOUNTPOINTS` | `disk-main-{ESP,root,swap,nix}` on `/boot`, `/`, swap, `/nix` |
| Swap and zswap | `$S 'swapon --show; cat /sys/module/zswap/parameters/enabled'` | the swap partition, `Y` |
| The signing key signs | `$S 'p=$(nix-build --no-out-link -E "derivation { name = \"sig-test-$(date +%s%N)\"; system = builtins.currentSystem; builder = \"/bin/sh\"; args = [ \"-c\" \"echo hi > \$out\" ]; }") && nix path-info --sigs $p && sudo nix store sign --key-file /run/keys/nix-signing-key $p && nix path-info --sigs $p && nix store verify --sigs-needed 1 $p'` | no `builder-<YYYYMMDDhhmmss>:` signature after the build, one after the signing, and the verify passes |
| Trusts its signing key | `$S grep trusted-public-keys /etc/nix/nix.conf` | `secretPublicKeys.nix-signing-key` of `discovered.json`, next to the key of cache.nixos.org |

NOTE; The system that `install` built predates the sshd host keys it records: builder's own entry in `/etc/ssh/ssh_known_hosts` (modules/ssh.nix) still lists the keys of the previous install. `nix-build` of the worktree after the install differs from `/run/current-system` in that file only. The first `update.nu update` brings it in line.

NOTE; Keep `ServerAliveInterval`: without it, the test script of 2026-12-25 hung after one of the reboots.

NOTE; A new generation that does not boot healthy within 5 minutes, eg with a failed unit, reboots the VM (`modules/health`). When the login drops during the checks, read the journal of the boot before with `$S journalctl -b -1`.

All rows held on 2026-12-26 (4 GiB VM), except the one of the health gate, which is new; the services then included `notify-drain`. The ones not about secrets also held on 2026-12-21, 2026-12-22 and 2026-12-25. The installed store path of 2026-12-26 was `dfly9na1…-nixos-system-builder-26.11.2553.58ac2f0e900f`.

## 8. Update with update.nu

`update.nu update` builds and activates the machine running it, from a checkout of the repository. This step adds a stub secret and a service that reads it, then updates builder from a checkout on builder itself.

Add to `modules/personality/builder/default.nix` in the worktree, marked as throwaway:

```nix
proesmans.secrets.stub-secret = {
  rotate = "Test stub, store any value";
};
systemd.services.stub-secret-reader = {
  description = "Read the stub secret";
  wantedBy = [ "multi-user.target" ];
  secrets = [ config.proesmans.secrets.stub-secret.name ];
  serviceConfig = {
    Type = "oneshot";
    RemainAfterExit = true;
    DynamicUser = true;
  };
  # Logs the digest of the value, never the value.
  script = ''
    echo "stub-secret sha256 $(sha256sum < "$CREDENTIALS_DIRECTORY/${config.proesmans.secrets.stub-secret.name}" | cut -d' ' -f1)"
  '';
};
```

The build must refuse a secret without a value. This ends with `builder declares the secret stub-secret, which has no value`:

```sh
cd "$W" && nix-build builder.nix -A system.config.system.build.toplevel --no-out-link
```

Make its value and note the digest the service should log (`deploy.nu` strips the trailing newline of the value):

```sh
cd "$W"
EDITOR=$E/editor ./maintainers/deploy.nu edit-secret builder stub-secret
printf '%s' https://discord.com/api/webhooks/0/ephemeral-stub-secret | sha256sum
```

Copy the checkout to builder. `update.nu` refuses to run outside a git checkout; a fresh `git init` satisfies it.

```sh
tar --exclude=.git -cf - . | $S 'rm -rf ~/experimental-nix && mkdir ~/experimental-nix && tar -xf - -C ~/experimental-nix && cd ~/experimental-nix && nix shell nixpkgs#git -c git init -q'
```

Then update. The secret comes with the system, so nothing has to be stored on builder first:

```sh
$S 'cd ~/experimental-nix && ./maintainers/update.nu update'
```

It builds on builder (15 to 36s with the closure present), runs the pre-switch check, and switches; `secret-stub-secret.service` and `stub-secret-reader.service` start.

| Check | Command | Expected |
|---|---|---|
| Runs the configuration of the worktree | `$S readlink /run/current-system` vs `nix-build builder.nix -A system.config.system.build.toplevel --no-out-link` | the same store path |
| A new generation | `$S ls /nix/var/nix/profiles` | `system-1-link` and `system-2-link` |
| Boot is healthy | `$S 'systemctl is-system-running --wait; systemctl --failed --no-legend'` | `running`, no failed units |
| Services are up | `$S systemctl is-active stub-secret-reader sshd nix-daemon build-next.timer` | `active` four times |
| The service read the secret | `$S journalctl -b -u stub-secret-reader -o cat` | `stub-secret sha256 <the digest above>` |
| Decrypted secrets | `$S sudo ls -l /run/keys` | the four secrets, root 0600 |
| Own known hosts entry | `$S ssh-keygen -F builder.alpha.proesmans.eu -f /etc/ssh/ssh_known_hosts` | the keys of `discovered.json` |
| The signing key signs | the test build under "Validate the install" | as there |

All rows held on 2026-12-26, when the services included `notify-drain`; the ones not about secrets also on 2026-12-21 and 2026-12-25. The store path of 2026-12-26 was `mi14793q…-nixos-system-builder-26.11.2553.58ac2f0e900f`.

## 9. Reboot

```sh
B=$($S cat /proc/sys/kernel/random/boot_id)
$S sudo systemctl reboot
for i in $(seq 1 60); do N=$($S cat /proc/sys/kernel/random/boot_id 2>/dev/null) && [ -n "$N" ] && [ "$N" != "$B" ] && break; sleep 5; done
```

| Check | Command | Expected |
|---|---|---|
| Booted the new generation | `$S 'readlink /run/current-system /run/booted-system'` | the store path that `update.nu update` activated, twice |
| Boot is healthy | the health and service checks under "Update with update.nu" | `running`, no failed units, the four units `active` |
| The boot passed the health gate | as under "Validate the install" | as there |
| Secrets decrypt after a reboot | `$S journalctl -b -u stub-secret-reader -o cat` | the digest of the stub secret, the same as before the reboot |
| The host private key and the machine-id survived | `$S 'cat /etc/machine-id; sudo ls -l /var/lib/secrets/host-key'` | the machine-id of the install; the file, root 0400, from install time |
| Swap and zswap | `$S 'swapon --show; cat /sys/module/zswap/parameters/enabled'` | the swap partition, `Y` |
| The signing key signs | the test build under "Validate the install" | as there |
| No unit warnings | `$S journalctl -b -p warning` | only kernel lines (MMIO Stale Data, no PCI, tpm_crb ACPI layout, cpufreq, GRO, `CONFIG_IMA_DISABLE_HTABLE`, `CPA detected W^X violation`) |

All rows held on 2026-12-26, except the one of the health gate, which is new; the services then included `notify-drain`. The ones not about secrets also held on 2026-12-21 and 2026-12-25.

## 10. Push from nous with update.nu

`update.nu push` copies a system built elsewhere to builder and makes it the system of the next boot. Done on 2026-12-22 right after a fresh and validated install, without `update.nu update` before it, and on 2026-12-25 and 2026-12-26 after `update.nu update` and a reboot.

Two things nous lacks for a real push are worked around for the test:

- **Signing:** builder's nix daemon accepts a path from the login account only with a signature by a key of its `trusted-public-keys`, and `boot-system` boots only what a signer other than builder signed. `update.nu push` signs with `/run/keys/nix-signing-key`, which nous lacks, so the throwaway test signer (`$E/sign.key`), which builder trusts since the install, takes that place during the test.
- **Reaching builder:** `update.nu` connects to the ssh service fact (`builder.alpha.proesmans.eu`), which does not resolve from nous, and checks its host key against the system known hosts of nous, which do not list the test VM. A temporary `~/.ssh/config` points the name at `builder.local` and its known hosts at the keys of `discovered.json`. It needs the `HostKeyAlias`, because ssh otherwise looks up the host key under the `HostName`. The `-o` options of `update.nu` do not set these, so the user config applies.

Rotate the host key pair first, so the push brings secrets that only the new key opens, and the rollback goes back to secrets that only the old one opens. `rotate-host-key-pair` wants the secrets committed: run it in a copy of the worktree with a git repository of its own, and copy `modules/personality/builder/secrets` back. Then store the new key on the running host. `deploy.nu` logs in with your default ssh keys and takes no identity file, so load the inspection key into an agent:

```sh
R=$E/rotate; mkdir "$R"; (cd "$W" && tar --exclude=.git -cf - .) | tar -xf - -C "$R"
(cd "$R" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm t &&
  python3 "$E/drive.py" ./maintainers/deploy.nu rotate-host-key-pair builder)
cp "$R"/modules/personality/builder/secrets/* "$W/modules/personality/builder/secrets/"; rm -rf "$R"

cd "$W"; eval $(ssh-agent -s) && ssh-add "$E/inspect"
python3 "$E/drive.py" ./maintainers/deploy.nu push-host-key builder bert-proesmans@builder.local
ssh-agent -k
```

Add a stub change to `modules/personality/builder/default.nix` in the worktree, marked as throwaway, like `environment.etc."stub-update".text = "update.nu push test\n";`. With `services.dbus.implementation = "dbus";` next to it, the push also changes a switch inhibitor, which boot has to accept. Then:

```sh
cd "$W"; umask 077
sys=$(nix-build builder.nix -A system.config.system.build.toplevel --no-out-link)
sudo install --mode=0400 "$E/sign.key" /run/keys/nix-signing-key   # push signs with it, about 635 signatures

jq -r '.sshHostPublicKeys[]' modules/personality/builder/discovered.json | sed 's/^/builder.alpha.proesmans.eu /' > "$E/known_hosts_fact"
printf '# THROWAWAY; update.nu push test of builder on the test VM. Remove after the test.\nHost builder.alpha.proesmans.eu\n  HostName builder.local\n  HostKeyAlias builder.alpha.proesmans.eu\n  GlobalKnownHostsFile %s\n' "$E/known_hosts_fact" >> ~/.ssh/config
./maintainers/update.nu push builder "$sys" --user bert-proesmans --identity "$E/inspect"
```

Remove the block from `~/.ssh/config` and the key (`sudo rm /run/keys/nix-signing-key`) right after. The push signs and copies the closure, prints `Done. The new configuration is …` from the host, and ends with `builder boots <system> next: reboot it to finish the update`; the profile gets the next `system-<n>-link`. Then reboot with the commands under "Reboot" and repeat the checks under "Validate the install".

NOTE; The run of 2026-12-22 signed with builder's own key, which `boot-system` accepted then. The later runs used the test signer.

| Check | Command | Expected |
|---|---|---|
| Booted the pushed system | `$S 'readlink /run/current-system /run/booted-system'` | `$sys`, twice |
| The stub | `$S cat /etc/stub-update` | its text |
| The checks under "Validate the install" | as there | as there; the secrets still decrypt and the machine-id is the one of the install |
| An unsigned system | before the push, `NIX_SSHOPTS="-i $E/inspect -o IdentitiesOnly=yes" nix copy --to ssh-ng://bert-proesmans@builder.alpha.proesmans.eu "$sys"` | `lacks a signature by a trusted key` |
| A system only builder signed | `$S sudo nix store sign --key-file /run/keys/nix-signing-key <system built on builder>`, then as the account builder, `echo '{"system":"<system built on builder>"}' \| sudo --non-interactive /run/current-system/sw/bin/boot-system` | `no signer of the fleet signed …` |
| Rollback | `$S sudo nixos-rebuild boot --rollback --no-reexec`, reboot | the previous system, `running`; with `switch` the changed inhibitor refuses it, and `sudo /nix/var/nix/profiles/system/bin/switch-to-configuration boot` finishes the rollback |
| The older generation opens its secrets | `$S journalctl -b -u stub-secret-reader -o cat`, after the rollback | the digest of the stub secret, from the file encrypted to the previous host key |

All rows held on 2026-12-26, where the rollback ran as the refused `switch` and the command that finishes it. The ones not about secrets also held on 2026-12-25, the first three also on 2026-12-22. The pushed store path of 2026-12-26 was `bddxaycv…-nixos-system-builder-26.11.2553.58ac2f0e900f`.

## Cleanup

- **The test worktree:** `git worktree remove --force /srv/projects/experimental-nix-testdeploy`. It holds the throwaway `master.recipients`, the host key pair and secrets of builder, its `discovered.json`, the inspection key, the config of the smaller VM and the stubs; none of it belongs in a commit.
- **The checkout on builder:** `$S rm -rf ~/experimental-nix`, while the inspection key still opens the login, once `update.nu update` has run from it.
- **The ssh config of the push test:** the `builder.alpha.proesmans.eu` block in `~/.ssh/config`.
- **The throwaway keys:** `rm -rf "$XDG_RUNTIME_DIR/ephemeral-deploy"`. A reboot or logout of nous also clears the tmpfs. The signatures of the test signer stay in the store of nous; they are by a key nothing trusts.
- **The VM:** it runs builder with throwaway keys and the stub. Boot it from the bootstrap ISO again before the next test, or remove it.
- **Before a real deploy:**
  1. Install from the main worktree, which holds the real master public key and host key pair of builder.
  2. Make the real webhooks with `edit-secret builder …`. Install generates `nix-signing-key` and records its public key in `discovered.json`: commit it, and update every host so they trust it.
