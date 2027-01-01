# CODE style ledger: Bert-Proesmans/nix (owner: CodeStyleOracle)

Snapshot: /srv/projects/nix, branch main, HEAD e786e27 (2026-09-12). All line numbers refer to it. Ledger rebuilt 2027-01-01.
Paths are relative to flake/ unless noted. NM = nixosModules, NC = nixosConfigurations, OL = NM/profiles/omega-loadbalancer.

## Role and evidence rules

- Only answer style requests from agents. Never edit, format, stage or commit in either repository; only this file is mine. Read-only git. No builds, no decryption, no subagents.
- CommentStyleOracle owns comments and option descriptions, CommitStyleOracle owns commits. Asked about those: name the oracle, answer only the code part.
- Per answer: compare nix HEAD with the snapshot, open every cited place again, answer per item (fits / deviates / no precedent, rank, citation, smallest fitting shape), name unchecked items, then log below.
- Ranks: firm convention / majority habit / one-off / no precedent. Recent hand-written code wins over old code. Inference is marked `[INFERENCE]`.
- This ledger, experimental-nix/reference/*style*.md and experimental-nix code are leads, never evidence.

## Coverage at e786e27

- Read in full: every live .nix file except library/network.nix. That is NM and profiles, NC/all.nix, buddy, freddy, 01-fart, 02-fart, development (wip files too), test-zfs_encrypted_swap, hardware-configuration.nix of every host that has one, flake.nix, treefmt.nix, devshells.nix, homeModules, overlays/*.nix, packages, library/{all,importers}.nix, documentation/flake.nix. Also crowdsec/lapi-setup.sh, tasks.py, the three workflows, .sops.yaml, .envrc, documentation/hyperv-vm.ps1.
- Top only: library/network.nix (first 40 lines; copied gist, see its line 1).
- Not read: overlay .patch files, READMEs, OL/setup.md, anything below archive/ (60 tracked files), encrypted files. History only through targeted `git log -S/-G`, blame and the removed lines of Nov 2025 to Jul 2026.
- Counting set "S" (94 files), used for every count below unless noted: `git ls-files 'flake/*.nix' | grep -vE 'archive/|library/|nixosModules/(haproxy|resilio)\.nix|/wip'`. Full-line comments are dropped where the count is about code. Until the correction of 2027-01-01 S was 89 files, without hardware-configuration.nix.
- Not house style: archive/, library/network.nix, NM/resilio.nix (adapted upstream), NM/haproxy.nix (its lines 1-3 say "Ripped from" two other repos), library/importers.nix (line 1 points to digga), wip*.nix (experiments).
- The five live hardware-configuration.nix files are hand-maintained and count as normal evidence: no generator header, commits without `--follow`: buddy 22, development 9, freddy 6, 01-fart 2, 02-fart 2. The two fart files have the same code; count them once.
- The same blocks exist on several hosts (tls-termination, database, certificates, backup, disks). Count them once.

## Comment style (maintained by CommentStyleOracle from 2027-01-01)

Kept as the earlier oracle left it, not re-verified here. Ask CommentStyleOracle; its ledger supersedes this section.
Counts here: 102 live flake .nix files, excluding archive/network.nix/hardware-configuration; 2360 full-line comments.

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

## Code style

### 1. Files and modules
- FIRM: one file per topic, named after the function on hosts, not the program: passwords.nix, pictures.nix, wiki.nix, identity.nix, mail-transfer.nix (NC/freddy/configuration.nix:8-28). Shared modules are named after the program or subject (NM/tailscale.nix, NM/smtprelay.nix). File names are kebab-case.
- FIRM: configuration.nix is a list of imports plus a few host-wide toggles, and ends with `system.stateVersion` (NC/buddy/configuration.nix:3-33,155-157).
- FIRM: `imports` lists sort the `./` paths alphabetically, `flake.profiles.*` last. 8 of 9 multi-file lists; exception NC/development/configuration.nix:10-18.
- FIRM: a topic file holds what belongs to its topic: dataset, secrets, service, unit tweaks, virtual host (NC/freddy/passwords.nix:10,17,39,179,185). Exceptions by design: certificate names and DNS credentials in certificates.nix, the proxy itself in tls-termination.nix.
- FIRM: a file in nixosModules/ is loaded on every host without registration (flake.nix:117, NC/all.nix:12-14), so it stays inert behind an enable option. Exceptions with unconditional parts: NM/facts.nix, NM/flake.nix, NM/nix-config.nix.
- FIRM: a profile has no options; importing it is the switch (OL/default.nix:1-12, NM/profiles/hypervisor/default.nix). Hosts import it as `flake.profiles.<name>`.
- HABIT: a host sets upstream `services.*` directly. No `proesmans.*` wrapper for a service that one or two hosts run; duplication between buddy and freddy is accepted (NC/buddy/database.nix against NC/freddy/database.nix:105-178). Shared by identical machines: becomes a profile.
- HABIT: non-module data is a bare Nix value, imported where used (NC/freddy/web-security.nix:69,75; OL/web-security.nix:49).
- Overlays are one folder per package, `_final: previous:` with `overrideAttrs (old: ...)` and `(old.patches or [ ]) ++` (overlays/vaultwarden/default.nix:1-7).

### 2. Module shape
- FIRM: header arguments are only those used (deadnix), `{ ... }:` when none. `lib` first when present, `config` last before `...`. lib+pkgs+config: 14 files as `lib, pkgs, config`. Exceptions: NM/internationalisation.nix:1, NC/buddy/identity.nix:1-6. `flake` moves around between `lib` and `config`. No `args@` or `inputs` argument.
- FIRM: `let cfg = config.<option path>; in` in every module with options that reads them more than once (10 top-level `cfg` bindings). Host files don't use a top-level `cfg`; they may use a local one (NC/freddy/web-security.nix:140,171).
- FIRM: `options.<path> = { ... };`, blank line, `config = lib.mkIf cfg.enable { ... };` (NM/filesystem.nix:14-23, NM/sops-secrets.nix:15-20). Host files and profiles use no `config =` wrapper, only anonymous inline modules do (NC/all.nix:50).
- HABIT: several independent topics or conditions: `lib.mkMerge [ ({ ... }) (lib.mkIf cfg.x.enable { ... }) ]` (NM/nix-config.nix:53-267, NM/sops-secrets.nix:20-71). 3 files.
- FIRM: namespaces. Own toggles: `proesmans.<topic>` (NM/vscode-server.nix:14). Options added to an upstream service: that service's own set (NM/crowdsec/crowdsec-service.nix:25). A complete service nixpkgs lacks: `services.<name>` (NM/smtprelay.nix:30).
- HABIT: a sub-feature is `<feature>.enable`, not `enableFeature` (NM/sops-secrets.nix:17, NM/vscode-server.nix:16).
- FIRM: types are written `lib.types.X`. `attrsOf (submodule ({ name, ... }: ...))` for named entries, name defaulted from the key (NM/crowdsec/crowdsec-service.nix:33-46). Secret paths: `pathWith { inStore = false; absolute = true; }` or `externalPath` (same file:49-54; NM/smtprelay.nix:50), not `str`.
- NO FIXED ORDER in mkOption: `type, default, example, description` (smtprelay, crowdsec, 2025-08 and later) against `description, type, default` (facts, nix-config). Consistent inside a file.
- FIRM: `mkDefault` in shared modules for values a host may change (NM/internationalisation.nix:11-32). `mkForce` to beat or empty an upstream default (NC/buddy/disks.nix:628). No `mkOverride`. `mkAfter` once (NC/freddy/web-security.nix:137).
- FIRM: `assertions` in shared modules and profiles (4 files), never in a host file; those use inline `assert`, see 5. Message: problem, then the fix (NM/profiles/remote-machine/initrd-ssh.nix:6-14).
- HABIT: a tweak to a unit of an optional service is wrapped: `systemd.services.postgresql = lib.mkIf config.services.postgresql.enable { ... }` (NC/buddy/database.nix:68). 4 units. Many others are not wrapped.

### 3. Attribute sets, lists, strings
- FIRM: no `with` in S (0 hits). Packages are spelled out: `pkgs.curl` (NC/development/configuration.nix:68-82). Last removal 2025-08.
- FIRM: `enable = true;` is the first attribute of its block. 59 of 59.
- HABIT: up to about 3 settings of a simple service are repeated dotted lines (services.openssh, NC/01-fart/configuration.nix:24-26); more become a block. Inside a block short leaves stay dotted: `autoScrub.enable`, `web.port` (NC/buddy/disks.nix:64-68, OL/monitor.nix:62-63).
- HABIT: a service is one `services.X = { }` block. Repeating the root for a separate topic is fine (OL/monitor.nix:12,44,58; `security.acme` at OL/tls-termination.nix:267,335).
- MIXED: a block with a single child. `systemd.services.haproxy = { serviceConfig = { ... }; };` (NC/freddy/tls-termination.nix:116) next to `systemd.services.sanoid.environment.TZ` (NC/freddy/backup.nix:103). Never a deviation by itself.
- HABIT: blank line between top-level definitions, none between closely related one-liners (NC/buddy/configuration.nix:23-33).
- MIXED: quotes around names that don't need them (`sops.secrets."buddy_ssh"`, `sops.secrets.mail-users`). Don't flag.
- HABIT: `rec` only for tiny sets that refer to their own port: 4 of 5 in facts.nix (NC/freddy/facts.nix:24). Otherwise `let` or `config.*`.
- HABIT: `inherit (x) y;` for same-name values, often from facts or serviceConfig (OL/tls-termination.nix:8, NM/smtprelay.nix:457, NC/buddy/hardware-configuration.nix:88). 18 uses. Not forced: NM/filesystem.nix:36 writes `device = cfg...device`, NC/freddy/hardware-configuration.nix:32 writes `networking.hostId = config...hostId`.
- HABIT: attribute sets in lists or passed as an argument get parentheses `({ ... })` (NC/freddy/web-security.nix:36-62, NM/nix-config.nix:54), but plain `{ }` is as common (NC/freddy/pictures.nix:247-268). Don't flag.
- FIRM: a long argument string is a commented list joined with `lib.concatStringsSep`, one option per line (NC/freddy/remote-fs.nix:107-172, OL/web-cache.nix:8-18, NC/buddy/disks.nix:87-116, rsync at NC/freddy/pictures.nix:473-502). 15 uses of the helper.
- FIRM: `lib.X` directly; the long form only for `lib.strings.normalizePath` (9) and `lib.lists.unique` (4). `builtins.*` for builtins without shorthand (19 lines), but `toString` is bare (16 of 16).
- HABIT: conditional parts: `lib.optional`, `optionals`, `optionalAttrs`, `optionalString`; `if/then/else` is rare. Defaults are merged with `//` (NC/buddy/backup.nix:34).
- MIXED: path joining. Interpolation mostly; `+ "/fullchain.pem"` in NC/buddy/identity.nix:131. No pipe operator.
- Generated code is nixfmt output; nixfmt, deadnix, shellcheck, shfmt, ruff and mypy run through treefmt.nix:3-16. Layout that nixfmt decides is not a style question.

### 4. Names
- HABIT: let-names for state directories: camelCase `<service>StatePath`, `<service>CachePath`, `<service>WalPath` (NC/freddy/database.nix:8-14, NC/buddy/pictures-provision.nix:15-18).
- HABIT: let-names for hosts and addresses: kebab-case `ip-buddy`, `fqdn-buddy`, `freddy-tailscale-ip` (NC/freddy/backup.nix:9-10, OL/monitor.nix:3-6). Exception: `managementMac` (NC/buddy/hardware-configuration.nix:95). Also `default-settings` (NC/buddy/backup.nix:5). Both styles are recent, one file may hold both. snake_case only in NM/smtprelay.nix:15-23 and for generated files.
- HABIT: unit names kebab-case with the subject first: `immich-move-data`, `buddy-online-tester`, `chroot-tree-builder`. Targets name a state or group: `buddy-online`, `chroot-tree`.
- HABIT: tmpfiles groups `"<number>-<subject>"` (NC/freddy/remote-fs.nix:11); without number: `"hugepages"` (NC/buddy/hardware-configuration.nix:59).

### 5. References, hardcoded values, guards
- FIRM: own and upstream NixOS units are referenced as `config.systemd.services.X.name` (44) or `config.systemd.targets.X.name` (27). Literals only for systemd's own units, generated `acme-<cert>.service`, and a few others (`mysql.service` NC/freddy/wiki.nix:123, `phpfpm-bookstack.service`, `tailscaled-autoconnect.service`).
- RECENT WINS: users and groups as `config.users.users.X.name` / `config.users.groups.X.name` (45 uses). Every owner/group line added since 2025-12-18 that survives uses it, except `"root"`; commit 0d85c11 (2026-02-21) replaced literals with it. Literals are older (`owner = "crowdsec"`, NC/freddy/web-security.nix:17-27; last one `group = "smtprelay"`, 2025-12-14).
- FIRM: addresses of hosts come from `config.proesmans.facts.<host>.host.<network>.address`, ports of services from `facts.<host>.service.<name>.port` (NC/freddy/mail-server.nix:36,49; OL/tls-termination.nix:27), MAC address and hostId from `facts.self` (NC/buddy/hardware-configuration.nix:88,95). Since 2969b73 (2025-12-02). FQDNs remain literals in a `let` (NC/freddy/remote-fs.nix:8). Literals left on development: its own addresses and hostId (NC/development/hardware-configuration.nix:23,53-60), other hosts at NC/development/configuration.nix:22,135.
- FIRM: a literal that repeats a value set elsewhere gets an inline `assert` on the source directly before it: 21 in 12 files, all since 2025-08-10. Forms: proxyPass (NC/freddy/pictures.nix:337-339), StateDirectory (NC/buddy/database.nix:77-86), port against facts (NC/freddy/identity.nix:51-53). Without message.
- HABIT: a path fixed by upstream is a `let` constant under `# Hardcoded upstream` (OL/monitor.nix:8-9). 5 files, NC/freddy/passwords.nix:6 words it differently.
- HABIT: a local service listens on `"127.0.0.1"` with a fixed port; the proxy reads the port back with `toString config.services.X.port` (NC/freddy/pictures.nix:76-77,339). Other: `127.69.55.1` at NC/buddy/computer-backup.nix:63.
- TRAP: `lib.assertMsg true "..."` at NC/buddy/backup.nix:49 never fails. Don't cite it as a guard.

### 6. systemd units
- FIRM: a custom unit with a shell body sets `enableStrictShellChecks = true;` (9 units, surviving lines all since 2025-08-17) and gets its programs from `path = [ ... ]`. Without strict checks: NC/buddy/configuration.nix:57-65 (one command) and the one-line preStart at NM/smtprelay.nix:386 and NM/profiles/remote-machine/initrd-ssh.nix:27.
- HABIT: order in a unit: description, dependencies, startAt, path, enableStrictShellChecks, script, serviceConfig, unitConfig last (NC/buddy/storage-provision.nix:16-51, NC/freddy/pictures.nix:415-514).
- HABIT: every package in `path` that isn't obvious gets its commands as trailing comment: `pkgs.iputils # ping` (NC/freddy/remote-buddy.nix:29-32).
- HABIT: periodic work uses `startAt`, not a separate timer (NC/freddy/pictures.nix:428, NC/buddy/configuration.nix:59). 0f80ea9 (2026-06-13) replaced a timer with it. `systemd.timers` only to adjust generated timers or for a monotonic one (NC/freddy/backup.nix:191, NM/profiles/hypervisor/default.nix:14).
- HABIT: availability and ordering are modelled with targets and dependencies: `requisite`/`wantedBy`/`after` on `buddy-online` (NC/freddy/remote-fs.nix:48-56), `partOf` on `chroot-tree` (NC/buddy/pictures-provision.nix:96-98). One small polling service drives the target (NC/freddy/remote-buddy.nix:22-70).
- FIRM: one or two serviceConfig values may be dotted, more become a block. Never more than 2 dotted in a file (20 lines in 11 files, blocks 24 in 18 files).
- MIXED: `RemainAfterExit = true` (3) against `"yes"`/`"no"` (4). Don't flag.
- HABIT: directories through StateDirectory, CacheDirectory, RuntimeDirectory (OL/web-cache.nix:394), otherwise `systemd.tmpfiles.settings` (7, one for kernel settings) above `.rules` (2). `unitConfig.RequiresMountsFor` for datasets (NC/freddy/passwords.nix:180).
- HABIT: bind and network mounts are `systemd.mounts` with options joined by "," (NC/freddy/pictures.nix:247-320). The rclone mount moved from a mount unit to a `Type = "notify"` service for robustness (7992b0d, 2026-03-22).
- HARDENING: a full block under `# Hardening` only in the self-written service module (NM/smtprelay.nix:423-452). Hosts only narrow the network of nginx and varnish (NC/freddy/tls-termination.nix:192-200). Self-written script units have no hardening at all: adding it has no precedent, leaving it out is normal.
- HABIT: start limits are calculated in a `let` from TimeoutSec, maxTries, bufferSec (NM/smtprelay.nix:455-466, NM/crowdsec/crowdsec-service.nix:194-205, NM/crowdsec/firewall-bouncer.nix:54-65).

### 7. Scripts
- HABIT: unit work goes inline in `script`. `pkgs.writeShellApplication` with `runtimeInputs` when a path to an executable is needed or for a tool on PATH (NC/freddy/pictures.nix:386-404, NC/01-fart/configuration.nix:36). `writeShellScriptBin` only for two one-liners (NC/buddy/backup-landing.nix:85-94). One separate .sh file (NM/crowdsec/lapi-setup.sh).
- HABIT: `lib.getExe` for executables in Nix strings (6, plus one `getExe'`). `${pkg}/bin/x` where the package has several programs or a store path is needed (NM/profiles/remote-machine/initrd-ssh.nix:22,28). In scripts: bare command names through `path`.
- HABIT: variables lowercase snake_case in `script` (NC/freddy/pictures.nix:447-462), UPPERCASE in writeShellApplication (same file:392, NC/01-fart/configuration.nix:49-50). `[ ... ]`, not `[[ ]]`. Quoted expansions. Messages to stderr with `>&2` when they report a state change or an error.
- MIXED: long flags are preferred where they exist in recent code (`mkdir --parents`, `ln --symbolic --force`, `cut --delimiter`), but short ones are normal (`install -d -m0755`, `chattr -R -i`, `ping -c 3 -w 10`). Only habit, never firm.
- No nushell file in nix (`git ls-files '*.nu'` is empty). Nushell style has no precedent here; the nearest is tasks.py.
- tasks.py: 14 `@task` functions, all with docstring; 9 helpers without. Typed signatures, snake_case. `subprocess.run([list], check=True)` (29 calls, shell=True once), flags spelled long and one per line, guard clauses with `raise`/`assert` first, early `return` when the user declines (tasks.py:185-221). Repeats blocks instead of extracting them (facts lookup at 359-390, 451-482, 524-555).
- Workflows: `name` on most steps, `run: |` blocks, `--log-format raw`; actions pinned by major version tag (.github/workflows/build-bootstrap.yaml:20-36).

### 8. Secrets
- HABIT: secrets are declared in the topic file, mostly before the service that uses them (after it at OL/monitor.nix:246). `= { };` when root may own it (15 lines), else `owner` and `restartUnits` (NC/buddy/identity.nix:55-61).
- FIRM: a service gets `config.sops.secrets.X.path`. Values inside a config or environment file go through `sops.templates."name"` with `placeholder` (NC/freddy/passwords.nix:25-34, NC/buddy/mail-transfer.nix:15-29).
- HABIT: `restartUnits` uses `config.systemd.services.X.name` (18 lines). No unit orders itself after sops.
- A non-yaml secret: `format = "binary"; sopsFile = ./X.encrypted.json;` (NC/buddy/computer-backup.nix:22-28).
- LoadCredential by hand only for syncoid (NC/freddy/backup.nix:165). SetCredentialEncrypted and systemd-creds: no precedent.

### 9. Storage
- FIRM: `disko.devices` in disks.nix holds disks and pools with `datasets = { };`. Base datasets are in filesystems.nix, a service's dataset in that service's file (NC/freddy/disks.nix:128-129, NC/freddy/filesystems.nix:5, NC/freddy/passwords.nix:10-15).
- FIRM: a dataset starts with `type = "zfs_fs";`. A service dataset then sets dotted `options.mountpoint` from a let-name and, in 10 places, `options.refquota`. Without quota: the three media datasets (NC/buddy/pictures-provision.nix:31-47).
- FIRM: a container dataset has an `options = { }` block with `canmount = "off"; mountpoint = "none";` first, then tuning (NC/freddy/filesystems.nix:146-166).
- HABIT: datasets needed at boot use `options.mountpoint = "legacy"` plus `mountpoint` (NC/freddy/filesystems.nix:48-53).
- FIRM: pools and datasets are named `<pool>/<kind>/<service>[/state|wal]`, on freddy below `encryptionroot/`. Disks by `/dev/disk/by-id` on hardware (NC/buddy/disks.nix:227), `/dev/sda` on virtual machines.
- HABIT: sanoid templates are let-values merged with `//` (NC/freddy/backup.nix:18-98).

### 10. Old against recent
- `with pkgs`/`with lib` gone since 2025-08. `mdDoc` survives once from 2024 (NM/internationalisation.nix:7).
- Inline `assert`, `enableStrictShellChecks` and `normalizePath` appear from August/September 2025 on.
- Facts as structured `host.*`/`service.*` with `uri` functions since 2025-12-02; config user references preferred since 2025-12/2026-02.
- Own haproxy module given up for upstream `services.haproxy` with a raw `config` string in December 2025 (aad5627, bb403cf). NM/haproxy.nix is now unused.
- Since May 2026 the changes are mostly small tweaks; no new structural convention.

### Traps
- NM/tailscale.nix:7 is switched off (`&& false`). NC/buddy/web-security.nix is not imported (configuration.nix:19). NC/buddy/dns.nix has the service disabled. Their style counts, their behaviour proves nothing.
- `bool == true` occurs (NM/nix-config.nix:132,146) but is no model to follow [INFERENCE].

## User decisions (not observations from nix)

- experimental-nix/AGENTS.md: linear code free of orthogonal concerns; use the systemd state machine and systemd as plumbing; bash only for redirection or starting a program, nushell for the rest; mark and verify assumptions; environment values may be hardcoded behind a guard clause.
- As reported by requesters in the log below, not seen by me: terminals on all hosts for bert-proesmans with restrictions per key; no ssh -R; the short reset-all-secrets; a comment must come to the point in its first sentence.

## Corrections made 2027-01-01

- "haproxy uses services.proesmans.haproxy" and the getExe/`/bin/` example NM/haproxy.nix:589 were cited as house style. The file is copied and no host uses it. Withdrawn.
- `lib.getExe` 16 uses: 6 in S, plus one `getExe'`. The rest came from copied or wip files.
- "74 uses of config.systemd.services.X.name": 44 services plus 27 targets in S. Literal exceptions were incomplete, see 5.
- Argument order "lib, (flake), pkgs, config. Not strict": lib first and config last is nearly strict; only `flake` floats.
- "docstring on all 12 tasks": there are 14 (`grep -c '^@task' tasks.py`).
- "mkEnableOption = one-line noun phrase (13 of 13)": not so; NM/filesystem.nix:15 and NM/internationalisation.nix:7 start with "Enable". Wording belongs to CommentStyleOracle.
- "nix has no key with options, so no precedent": wrong. `command="systemctl default"` stands at NM/profiles/remote-machine/initrd-ssh.nix:63-64. True only for restrict, from= and port options.
- Coverage gaps (rest of freddy, buddy after disks.nix, test host, documentation/flake.nix) are closed.
- "Tailnet: extra flags never in nix": too broad. `extraDaemonFlags = [ "--no-logs-no-support" ];` stands in all three tailscale blocks (NC/freddy/private-network.nix:10). Extra up/set flags: none.
- "`config.` prefix for a single definition only under archive/": live too, inside submodules: NM/facts.nix:150, NM/crowdsec/crowdsec-service.nix:104.
- hardware-configuration.nix "not purely generated, weak evidence" (my own entry of today, and "not house style" in the older ledger): wrong, see Coverage. Effect: S 89 to 94, `inherit (x)` 17 to 18, tmpfiles.settings 6 to 7. No rank changed.

## Commits

Maintained by CommitStyleOracle in nix-commit-style-oracle.md. The one-line summary that stood here is dropped in favour of that ledger.

## Answered questions

### 2026-12-26, agent 935 (review of experimental-nix, origin/main..d9edfa3)
Review subagents may each send one batch; answer the sender, per item: firm convention / majority habit / one-off + path:line. Don't edit experimental-nix.

1. Errors in its reference/code-style-bert-proesmans-nix.md? Too strong: every mkForce commented (33 of 59 have no adjacent comment), scripts use long flags (mixed), ### banner (one-off, NC/freddy/pictures.nix:438), DEBUG always trailing (NC/buddy/tls-termination.nix:37), WORKAROUND = numbered steps (1 of 5 in hosts), bare # separates paragraphs (138 direct vs 84). ERROR also means hard requirement (NM/sops-secrets.nix:34).
2. Long stacked blocks? In keeping. Blocks: 58% 1 line, 84% <=3, 8% 6+, 12% with 2+ tags. Long essays use @@ headings (NC/buddy/disks.nix:119). Descriptions: 114 total, 84 one-line, 111 <=5 lines, so 8+ is heavy.
3. Scripts? No .nu in nix. tasks.py: docstring on all 12 tasks [corrected 2027-01-01: 14] and none of 9 helpers, `# USAGE;` on 10, no tags in docstrings. No environment-variable blocks anywhere. Flags get trailing comments.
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
- Tailnet: netfilter mode, ACLs, extra flags, kernel modules, key expiry never in nix. tailscale0 firewall rule f3b8c17 -> removed adb6a35; tailnet services have no opening, so nix probably relies on tailscaled accept rules [inference]. NM/tailscale.nix disabled from its only commit ea0f00c. mkEnableOption = one-line noun phrase (13 of 13) [corrected 2027-01-01: two start with "Enable"].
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
- Advice: derive forwarding options from the sshd settings, in a `let` at the key list itself; gale/facts.nix TODO must also mention the refused media login; "its own address there" for from=. nix has no key with options, so no precedent [corrected 2027-01-01: `command=` has precedent, NM/profiles/remote-machine/initrd-ssh.nix:63-64].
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

## 2027-01-01, Main: pre-warm of the code ledger
- Question: none; study the source and rebuild this ledger. Result: sections Role to Corrections above. No verdict given to anyone.
- The answers above this entry were given by the earlier oracle. Their claims about nix history and experimental-nix were not re-verified, except where a correction says so.

## 2027-01-01, Main: hardware-configuration.nix is normal evidence
- Question: verify that the live files are hand-maintained, correct the ledger, report effects. Verdict: confirmed at e786e27 with `git log --oneline -- <file>` and a search for generator headers (none). Counts and exceptions updated in sections Coverage, 3, 4, 5, 6.
