# Style oracle memory: Bert-Proesmans/nix

Repo: /srv/projects/nix, read at commit e786e27. Line numbers below refer to that commit.
Protocol: check source again before each answer, cite path:line, log the question here, correct older entries when new evidence contradicts them.

Paths are relative to flake/ unless noted. Abbreviations: NM = nixosModules, NC = nixosConfigurations, OL = NM/profiles/omega-loadbalancer.

## Coverage

- Read in full: flake.nix, treefmt.nix, devshells.nix, .sops.yaml, tasks.py, workflows, READMEs, library/importers.nix, all live NM (incl. profiles), overlays, packages/bootstrap.nix, NC/all.nix, NC/freddy/pictures.nix, NC/buddy/configuration.nix.
- Comments + adjacent line only, output cut off: rest of NC/buddy (through part of disks.nix), homeModules, 01-fart, 02-fart, development, start of NC/freddy.
- Not read beyond greps: rest of NC/freddy, NC/buddy files after disks.nix, test-zfs_encrypted_swap, documentation/.
- Not house style: library/network.nix (copied gist, only first 420 lines read), hardware-configuration.nix, **/archive/**.
- NM/resilio.nix is adapted upstream code (`with lib;`, bare mkOption); don't cite as house style.

## Evidence base

Counts: 102 live flake .nix files, excluding archive/network.nix/hardware-configuration; 2360 full-line comments.

### Comment tags: `# TAG; Text`
- Semicolon, not colon. Full-line counts: NOTE 306, WARN 146, ERROR 124, REF 71, HELP 45, SEEALSO 30, TODO 23, WORKAROUND 5, HINT 4, WARNING 2.
- Capital after tag: 599 vs 32 lowercase (NOTE/WARN/ERROR/HELP/TODO); several of the lowercase ones start with an identifier.
- Meaning is inferred from usage, no written definition found:
  - NOTE context/reason; WARN caution, coupling or side effect; ERROR approach that fails or hard constraint
  - HELP how to tune/extend; REF external URL; SEEALSO related option/file (sometimes URL); SOURCE origin of copied code
- Examples: NM/nix-config.nix:168-187, OL/memory-handling.nix:57-80, NM/profiles/remote-machine/initrd-ssh.nix:40-50
- Order when stacked varies; REF/SEEALSO usually close the block.
- Outliers: tasks.py:121,162 `USAGE:`; NC/development/configuration.nix:90 `Note;`; NC/freddy/pictures.nix:91 `#REF;`

### Comment prose
- Most comments are untagged; full-line untagged start 858 upper / 539 lower (includes commented code and wrapped lines).
- Trailing comments: short, 203 upper / 80 lower, 2 end in a period. Used for units, enum values, purpose (NC/freddy/pictures.nix:127-140).
- Empty `#` line separates paragraphs inside one block.
- `eg` / `aka` without dots; `;` introduces lists and commands ("Verify with;").
- `_word_` for emphasis (76 lines), caps and `!` for danger. First person and informal tone occur.
- Long lines are common: of 3042 comment lines in all live .nix (incl. network.nix), 563 >100 cols, 282 >120.
- Section banners: `## Section about X ##` (NM/nix-config.nix:55), `# @@ Title @@` (NC/buddy/disks.nix:119).
- Disabled code stays commented, often with reason or `# DEBUG`.

### Nix code
- Formatter: nixfmt + deadnix; shellcheck, shfmt, ruff, mypy for the rest (treefmt.nix).
- Module: `let cfg = config.<path>; in { options...; config = lib.mkIf cfg.enable {...}; }` (NM/vscode-server.nix, NM/sops-secrets.nix).
- Own options under `proesmans.*`; additions to upstream services stay under `services.*`. haproxy uses `services.proesmans.haproxy`.
- Explicit `lib.` / `pkgs.` prefixes; no `with pkgs` in live code, `with lib` only in resilio.nix.
- Args one per line when nixfmt expands; common order lib, (flake), pkgs, config, `...`. Not strict.
- Unit references via `config.systemd.services.X.name` (74 uses); literals for network.target, acme-*.service.
- Inline `assert` guards hardcoded couplings (NC/freddy/pictures.nix:338,367; OL/monitor.nix:260).
- `lib.getExe` preferred (16) but `${pkgs.X}/bin/` also exists (NM/haproxy.nix:589).
- lib.mkMerge with parenthesised sections for multi-topic modules (NM/nix-config.nix:53).

### Commits
- Short subject, usually capitalised, no conventional-commit prefix, no trailing period; bodies are uncommon.

## Answered questions

### 2026-12-26, agent 935 (review of experimental-nix, origin/main..d9edfa3)
Review subagents may each send one batch; answer the sender, per item: firm convention / majority habit / one-off + path:line. Don't edit experimental-nix.

1. Errors in its reference/code-style-bert-proesmans-nix.md? Too strong: every mkForce commented (33 of 59 have no adjacent comment), scripts use long flags (mixed), ### banner (one-off, NC/freddy/pictures.nix:438), DEBUG always trailing (NC/buddy/tls-termination.nix:37), WORKAROUND = numbered steps (1 of 5 in hosts), bare # separates paragraphs (138 direct vs 84). ERROR also means hard requirement (NM/sops-secrets.nix:34).
2. Long stacked blocks? In keeping. Blocks: 58% 1 line, 84% <=3, 8% 6+, 12% with 2+ tags. Long essays use @@ headings (NC/buddy/disks.nix:119). Descriptions: 114 total, 84 one-line, 111 <=5 lines, so 8+ is heavy.
3. Scripts? No .nu in nix. tasks.py: docstring on all 12 tasks and none of 9 helpers, `# USAGE;` on 10, no tags in docstrings. No environment-variable blocks anywhere. Flags get trailing comments.
4. Tags in descriptions? 3 of 114: NM/facts.nix:50 NOTE;/REF;, NM/nix-config.nix:29 WARNING;, NM/smtprelay.nix:141 WARNING:. Never WARN;/SEEALSO;. References are prose "See <url>".
Also: dated tag is `NOTE(YYYY-MM-DD);`, 3 uses (NC/buddy/database.nix:87).

### Pending from 935
Scope now includes 02a7217. Expected senders: SecretsModule, DeployScript, SudoHelpers, SigningTrust, UpdateScript, PictureStorage, PictureProxy, PictureDatabase, Tailnet.
For the last four, cite how nix comments the same setting. Counterparts:
- PictureStorage: NC/freddy/{pictures,remote-fs,remote-buddy,filesystems}.nix, NC/buddy/{storage-provision,filesystems}.nix
- PictureProxy: NC/freddy/{pictures,tls-termination}.nix, NC/buddy/tls-termination.nix, NM/profiles/omega-loadbalancer/{tls-termination,web-cache}.nix
- PictureDatabase: NC/{freddy,buddy}/database.nix, NC/buddy/pictures-provision.nix
- Tailnet: NC/{freddy,buddy}/private-network.nix, NM/profiles/omega-loadbalancer/private-network.nix, NM/tailscale.nix
- Read in full since: freddy/{remote-fs,remote-buddy,tls-termination,database,filesystems,private-network,facts}.nix, buddy/{pictures-provision,storage-provision,filesystems,tls-termination,private-network,facts}.nix (supersedes the Coverage section for these).
- Tailnet: all three services.tailscale blocks are uncommented; NM/tailscale.nix is disabled WIP.
- Same text on both hosts (count once): media recordsize essay, postgres dataset and WAL notes, haproxy/nginx blocks.
- Dataset comments: `NOTE; Base dataset for ...` first inside the attrset; `WARN; To be backed up !` above mountpoint (freddy/database.nix:27).
- Sent 935 this map on 2026-12-26; waiting for the nine batches.

### 2026-12-26, answered: Tailnet, PictureDatabase, SigningTrust, PictureProxy, PictureStorage (first batches; Proxy and Storage will send wording)
General: history questions answered with `git log --all -G<regex>`; commit messages have no bodies, so reasons come from comments only.
- Tailnet: netfilter mode, ACLs, extra flags, kernel modules, key expiry never in nix. tailscale0 firewall rule f3b8c17 -> removed adb6a35; tailnet services have no opening, so nix probably relies on tailscaled accept rules [inference]. NM/tailscale.nix disabled from its only commit ea0f00c. mkEnableOption = one-line noun phrase (13 of 13).
- PictureDatabase: Immich dump off since 2f5126e, no reason; no postgresqlBackup, shared_buffers, load-key, zrepl ever. sanoid replaced a commented autoSnapshot block (5442c22 -> c674f55). receive:append not recorded as deliberate protection.
- Procedures: untagged lead-in ending in `;` + numbered steps (NC/freddy/mail-server.nix:20-30), not WORKAROUND;. Warnings go at the setting that causes the effect.
- SigningTrust: secret-key-files at NC/development/configuration.nix:25-26 (84497f3). Tested nix 2.35.6: missing key file fails every build. trusted-public-keys merges, no extra- needed. TODOs are 1-2 lines (NC/freddy/backup.nix:120).
- PictureProxy: no slicing ever; Range handling 9c27c53; whitelist only matches 400; bouncer iptables by default; nohostname never. For nginx prefer options over raw lines. ERROR; without log line is fine.
- PictureStorage: only rclone SFTP + mergerfs (2111e87). Chroot Match block db1109f/adc8e14, removed 73c5da8. 5T flag 69c745b, effect never confirmed. Per-flag comments, stacked block only for interactions.
Still to come: SecretsModule, DeployScript, SudoHelpers, UpdateScript.

### 2026-12-26, answered: DeployScript, SecretsModule, SudoHelpers (first batches)
- Host key: separate age key is deliberate, "allows rotating both independently" (NM/sops-secrets.nix:40-45). ssh host key as identity was used 107a5d9/61c78e8 (2024-05), dropped 066d0f1/cf75761 (2024-08). TPM only a TODO (NC/buddy/disks.nix:618).
- Secrets to units: sops path to the upstream option, templates for config files, restartUnits via config...name; no ordering after sops anywhere. noswap only in archived microvm code; buddy swap randomEncryption, uncommented.
- Key change: `invoke sops-files-update` (tasks.py:161-181); no rotation or start-over procedure.
- Tested git 2.56.1: `git stash push --include-untracked -- <pathspecs>` fails (128) and leaves the tree unchanged when one pathspec is unmatched. deploy.nu undo-help relied on the opposite.
- ERROR; puts the failing approach first. REF; is followed by a URL. No tags in docstrings/help text. `idem` never used.
- Deploy account: never polkit, sudo rules or sockets; forced command only for initrd unlock (initrd-ssh.nix:55-64).
Still to come: UpdateScript; second batches from PictureProxy, PictureStorage, PictureDatabase.

### 2026-12-26, answered: UpdateScript (first), DeployScript and SecretsModule (final wording); SudoHelpers final wording had no objections, so no reply (they allowed silence)
- Updating hosts: push only, `invoke rebuild` (tasks.py:501-606) since 966bc1f/9fa884d; no autoUpgrade or pull tool ever; signing gap noted at NM/nix-config.nix:107-108.
- Tested nix 2.35.6: store verify trusts keys in secret-key-files, and without --sigs-needed 1 accepts any locally built path.
- Tested: `:/modules/*.age` passes unchanged through bash and nushell, zsh refuses it. My earlier reason to DeployScript ("shell expands them") was wrong; corrected.
- Operator recipes belong in a comment at the thing they concern, file headers included (flake/flake.nix:145-185). Help text: at most two short paragraphs (tasks.py:327-334).
- Printed messages: semicolon only after a tag; no precedent for a lead-in ending in `;`.
Still possible: second batches from PictureProxy, PictureStorage, PictureDatabase, Tailnet.

### 2026-12-26, final wording rounds: Tailnet, UpdateScript
- Assertion messages: state the problem, then the fix as its own sentence, "To fix this, set ..." (NM/profiles/remote-machine/initrd-ssh.nix:9-12, NM/crowdsec/crowdsec-service.nix:137-140). Describe what the assertion checks.
- Trailing comment on a flag: say when or why it applies.
- UpdateScript closed, no objections left. NIXOS_NO_CHECK is kept by sudo and sudo-rs (nixpkgs switchable-system.nix).
Still possible: second batches from PictureProxy, PictureStorage, PictureDatabase.
- SigningTrust final wording approved, no objections. Optional trim: "one key per name" explained in both builder/default.nix and modules/secrets.
- UpdateScript late NOTE in boot-system.nu: checked, true (switch inhibitors skip boot), stayed silent.
- SudoHelpers tang-arm.nu: comment approved. Tested: `^cmd | print --stderr` ignores a failed cmd in nushell 0.116.1 but not 0.117.0; `| collect |` in between raises in both.
- PictureProxy final wording: approved except web-security.nix:62 (list misses the plugins) and the plugin_dir NOTE (rewritten). Noted that nix wanted request coalescing (OL/web-cache.nix:158).
Still possible: final wording from PictureStorage and PictureDatabase.
- SigningTrust: secret-key-files WARN reworded (reboot or start the secret unit).
- PictureDatabase final wording: objected to restore that destroys the dataset before the backup is proven; keep the encryptionroot REF as the reason for NOT sending the root (the article's failure needs a stale root on the receiver); keep the primarycache measurement (metadata 1.29 s, default 0.40 s, their test) as ERROR;. Commands are indented below numbered steps (NC/buddy/identity.nix:177-185).
Still possible: final wording from PictureStorage, a second round from PictureDatabase.
- PictureDatabase round 3: restore procedure approved, small additions asked (space for both copies, stop immich-server by name, clean up the leftover on buddy, as root). A comment about an absent setting needs an empty line before the next setting's comment.
Still possible: final wording from PictureStorage.
- PictureProxy closed: final texts approved. A NOTE about a dropped setting should name that setting.
- PictureStorage final wording: approved with small changes. Comments go inside generated config files, next to the setting (NC/freddy/remote-fs.nix:72-73). Journal line under ERROR; is a firm habit (NC/freddy/pictures.nix:110-112). Measurements are rare in nix; name the conditions. freddy moves media at least once a day (every 28 min if >10% full).
All nine topics have had a final-wording round. Waiting only for possible follow-ups.
- SigningTrust: key name now holds date and time, one-key-a-day NOTE deleted; approved. Second WARN (non-root local stores) reworded.
- PictureStorage last check: objected to the freddy migration steps (immich-move-data is a simple service, so start returns early; old journal line can match). Suggested start --wait and --lines=0. Asked to record the loss of sync = "always".

## Final sign-off for 935 (experimental-nix, uncommitted diff on 02a7217, 29 files)
- Approved, no firm departures. Six optional items sent:
  1. gale/backup.nix:15-16: zfs send / receive listed apart, nothing says to pipe them (content).
  2. gale/pictures-storage.nix:27-30: "host key" means the age key elsewhere; say "sshd host key of buddy" (habit).
  3. deploy.nu:668: passive, name nixos-anywhere as the actor (habit, their voice rule).
  4. deploy.nu:355: repeats binary-cache/default.nix:11, keep one plus SEEALSO (taste).
  5. deploy.nu:756: "secret it generates" vs "key pair" (taste).
  6. Comment width over 120: client.nix:42, pictures-storage.nix:27, buddy/pictures.nix:43 (taste).
- Repetition judged fine: ssh NOTE in deploy.nu and update.nu, kernel module lock sentence.
- Not checked: build, evaluation, nu-check, a real restore route between buddy and gale.

## After the sign-off
- PictureProxy (video cache dropped): no objection. Taste: name the not_replicated rule that keep_sender leaves out, "Also prunes". zrepl behaviour itself not verified.
- DeployScript (short reset-all-secrets accepted by the user): nothing firm. Say in help that installed hosts need a reinstall; backup.nix:38 "replaces the zfs-key" => "deletes the zfs-key, and the next install of gale makes a new one"; printed command goes last on the line; simpler NOTE on volume keys.
- PictureProxy, final: "thumbnails and previews" wording in tls-termination.nix approved. zrepl keep_sender behaviour was tested by PictureDatabase (their report, not seen by me).

## 935: `restrict` on all authorized ssh keys (experimental-nix, uncommitted on 1539656)
- Habit: a module that sets more than one thing uses one `config = { }` block; `config.` prefix only for a single definition (experimental disko/default.nix:96; nix only under archive/).
- Option shape matches modules/mdns/default.nix. `## SSH` heading below ssh options: drop (taste). Comments fine; second WARN should name the lockout.
- Content: nous has the same remote development block as devlin but no opt-out, its forwarding settings are dead now (evaluated).
- Tested with sshd: `restrict command="…" key` refused, `restrict,command="…" key` accepted.

## 935: key options at the callsite (replaces the rejected restrict option)
- User: terminals on all hosts for bert-proesmans, as many restrictions as possible at each key.
- Advice: derive forwarding options from the sshd settings, in a `let` at the key list itself; gale/facts.nix TODO must also mention the refused media login; "its own address there" for from=. nix has no key with options, so no precedent.
- Tested with sshd: restrict,pty refuses -L and -R; port-forwarding allows both; sshd AllowTcpForwarding=local refuses only -R; from= refuses other addresses.
- Open for the user: AllowTcpForwarding "local" on devlin and nous. HEAD bb6bcb7 still contains the rejected option.
- Follow-up: user needs no ssh -R, "local" applied on devlin and nous, != "no" in common.nix: OK. Comment corrected: "local" limits direction, not destination (tested: -L reached cache.nixos.org). permitopen= not advised, the key gives a shell anyway.

## 10252: why age files and not SetCredentialEncrypted= (experimental modules/secrets/default.nix)
- Place the NOTE above ageFile, not at store (ramfs). A NOTE stands at the thing it explains.
- Dropped "again after a reinstall": only true when the key in /var/lib/systemd takes part, not for --with-key=tpm2 [INFERENCE].
- systemd-creds keys: TPM, /var/lib/systemd/credential.secret, or both (man systemd-creds, 262).
- User rejected my 3-line NOTE above ageFile: "does not get to the point". Replaced by one line: "Only the host itself can encrypt values for SetCredentialEncrypted=. With age, its public key is enough."
- LESSON for every comment: state the point in the first sentence, then stop. Leave out mechanism that a man page or the code already gives.

## 10252: rework of the deploy.nu comments (0637b35 and newer)
- Patch /tmp/deploy-nu-comments.patch against 5423b6d, comments only. Point first, one line where possible, mechanism dropped when the code, an error text or a parameter says it.
- Wrong before: plaintext "deleted as soon as that program is done" (edit-secret keeps it until the run ends); destination is not handed to nixos-anywhere; the previous host key lets old generations decrypt, not boot.
- update.nu has twin NOTEs in ssh-run, untouched.

## 935: store-host-key in nushell (/tmp/shk-clone, 77e6f86)
- "nushell cannot set a umask" is FALSE: builtin `umask rwx------` (string form, 077 is refused), 0.116.1 and 0.117.0, applies to externals, save and o>. Replaces the NOTE.
- collect matters only when decrypt writes the key and then fails; tested with a fake systemd-creds.
- A WARN that protects a line is repeated at that line, no SEEALSO.
- Applied by 935, who reports a passing VM test (sudo, real systemd-creds, emulated TPM). rebind-volumes.nu keeps its longer WARN on cat.
