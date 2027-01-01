# CommentStyleOracle: how comments, descriptions and messages are written in `nix`

Snapshot: `/srv/projects/nix` at e786e27 (2026-09-12). All citations refer to it. Written 2027-01-01.

## Role and evidence rules

- Answer style questions from other agents, nothing else. No edits, commits, builds, decryption or subagents. This file is the only one I write.
- Domain: comments, option descriptions, script help, assertion and warning messages. Code shape goes to `CodeStyleOracle`, commits to `CommitStyleOracle`.
- Open the cited place again before each answer. This ledger, `nix-style-oracle.md` and `reference/*style*.md` are leads, not evidence. experimental-nix code is never evidence of `nix` style.
- Rank: **firm** / **majority** / **one-off** / **no precedent**. Recent hand-written code wins over older. Mark guesses `[INFERENCE]`.
- Per item: verdict, rank, citation, smallest wording that fits. Name what was not checked.
- First on every request: `git -C /srv/projects/nix rev-parse HEAD`. If it moved, diff from e786e27 and recheck the cited lines.

Path aliases: `NC/` = `flake/nixosConfigurations/`, `B/` = `NC/buddy/`, `F/` = `NC/freddy/`, `D/` = `NC/development/`, `Z/` = `NC/test-zfs_encrypted_swap/`, `M/` = `flake/nixosModules/`, `OL/` = `M/profiles/omega-loadbalancer/`, `RM/` = `M/profiles/remote-machine/`, `home` = `flake/homeModules/users/bert-proesmans/default.nix`.

## Decided by the user (experimental-nix; NOT observations of `nix`)

- He rejected a 3-line NOTE above `ageFile` with "does not get to the point". It was replaced by one line, still in place at 447cf9c, `experimental-nix/modules/secrets/default.nix:26`: `# NOTE; Only the host itself can encrypt values for SetCredentialEncrypted=. With age, its public key is enough.`
- The lesson noted from that: **state the point in the first sentence, then stop.** Leave out mechanism that a man page or the code already gives. Source: old ledger lines 155-160, I did not see the conversation.
- This overrides the long blocks found in `nix`. Precedent for a long block is not a licence to write one.
- `experimental-nix/AGENTS.md` asks to "clearly mark assumptions". For wording see "Assumptions" below.

## Coverage

- Read in full, comments with their code: `flake.nix`, `all.nix`, `tasks.py`, `treefmt.nix`, `devshells.nix`, `.sops.yaml`, workflows, both READMEs, `importers.nix`, `bootstrap.nix`, `home`, overlays (nix files), `documentation/flake.nix`, `hyperv-vm.ps1`; every live file of buddy, freddy, 01-fart, 02-fart and test-zfs_encrypted_swap; development except most `wip*.nix`; all shared modules and profiles except the rest of `resilio.nix`; `OL/setup.md`.
- Partly: `wip-crowdsec.nix`, `wip-gatus.nix` in full; other `wip*.nix` only their comment lines; `resilio.nix` lines 1-140; the vaultwarden patch.
- Searched only: `archive/` (absence searches), history (tag counts at 7 dates, blame of every comment line).
- Not read: `library/network.nix`, outline patches, encrypted files, `archive/` in full.
- Corpus for counts: 106 live files, 97 of them `.nix`; without `archive/`, `library/network.nix`, `resilio.nix`, `haproxy.nix` (excluded since the correction of 2027-01-01), `wip*`, encrypted files. 2910 full-line comments in 1190 blocks (consecutive lines), 370 trailing ones (rough regex, a few false hits). Counts are raw: text pasted into two hosts counts twice. Unique tagged texts are about 3/4 of the raw count.
- Patterns: full line `^\s*(#+|//)`, tag after it `^\s*[A-Z]{2,}(\([^)]*\))?;`, trailing ` # ` outside double quotes.

## Copied text: do not cite as his voice

- `M/haproxy.nix`: whole file, don't cite. Adapted from two other repositories (its lines 1-3; 44 and 24 of its 269 distinct lines match those sources literally), then heavily rewritten in 0b43c20. Lines 85, 562, 588, 590 come from the sources; 5, 31, 39 are in neither source. All hosts import it, none uses it: nothing outside the file ever set `services.proesmans.haproxy`. It replaced upstream `services.haproxy` from 782bb09 (2025-12-08) until aad5627 moved it aside (2025-12-18). The hosts use upstream `services.haproxy` with `config = ''`; those comments stay citable.
- `F/passwords.nix` lines starting with `##`: Vaultwarden's example env file `[INFERENCE]`.
- `F/wiki.nix:105-111`, including the only `Note:`: BookStack's example env file `[INFERENCE]`.
- `B/dns.nix:37-46,52-53,131-134`: declared at line 36 (`SOURCE;`) and 131 (`DOC;`).
- `M/smtprelay.nix:211-326` descriptions: smtprelay's example ini `[INFERENCE]`. The `tls.*`, `allowed_users` and `aliases` descriptions read as his.
- `flake/library/importers.nix`: from digga (line 1). The only `/* */` doc comments live there.
- `B/disks.nix:95-112`: smartd manual `[INFERENCE]`. Mozilla TLS header lines: generator output.
- `B/configuration.nix:84-92`, `D/hardware-configuration.nix:35-41`, `home:27-42`: lower-case or textbook phrasing, probably from other repositories or manuals `[INFERENCE]`. `OL/web-cache.nix` is based on a template (line 30), the tagged comments are his.
- `hardware-configuration.nix` is NOT generated here. No file carries a generator header, and buddy's and development's hold hand-written comments. Citable.

## Ten strongest conventions

1. **firm** `# TAG; Text`: capital tag, semicolon, space. 789 tagged lines; outside that form: 2 `USAGE:`, 1 `Note;`, 1 `See also;`, 1 `SEEALSO` without semicolon, 1 `#REF;`, 1 `REF;https`. `F/remote-fs.nix:133`
2. **firm** Text after the tag starts with a capital, unless it starts with an identifier, path or command (620 upper, 62 lower; the lower ones are nearly all identifiers). `F/pictures.nix:505`
3. **firm** Short descriptions of what a line does stay untagged; 628 of 1190 blocks have no tag. `NC/01-fart/configuration.nix:15`
4. **firm** A comment stands directly above the thing it explains, without an empty line (1027 of 1190 blocks are followed by code; most of the rest close a list, head a section or explain something absent). `F/remote-fs.nix:131`
5. **firm** A value's unit, meaning or default is a short trailing comment without period (median 18 characters, 1 of 370 ends in a period). `B/backup.nix:57`
6. **firm** A command or list follows a lead-in that ends in `;`, not `:` ("with;", "using;"). Command on the next comment line, or on the same line when short. 32 command lead-ins, 1 with a colon. `NC/01-fart/configuration.nix:58`
7. **firm** `REF;` holds a bare URL on its own line, directly below the claim it supports (73 of 73 have a URL; 56 of 63 stacked ones without a separating `#`). `NC/buddy/configuration.nix:62`
8. **firm** Short blocks: 58% one line, 84% at most three, 8% six or more. `OL/web-cache.nix:96`
9. **firm** Only ASCII typography: no em dash, arrow, ellipsis character or curly quote; `..`, `->`, `=>`, `eg`, `aka` instead. `B/backup.nix:22`
10. **majority** Warnings are blunt and often end in `!` (WARN 67 of 148, ERROR 43 of 125, NOTE 51 of 308, HELP 2 of 46). `B/identity.nix:27`

## Tags

Full-line counts. Meaning is read from usage; `nix` has no written definition.

| Tag | Count | Meaning by usage | Exemplar |
|---|---|---|---|
| `NOTE;` | 308 | fact or reason the code does not show | `B/mail-transfer.nix:36` |
| `WARN;` | 148 | trap, coupling, side effect, or "this must hold" | `B/pictures-provision.nix:103` |
| `ERROR;` | 125 | what fails, is unsupported, or is a hard requirement (22 of 98 unique texts say must / do not) | `B/identity.nix:299`, `M/sops-secrets.nix:34` |
| `REF;` | 73 | URL of documentation, issue or source; 8 are pinned to a commit | `B/disks.nix:71` |
| `HELP;` | 46 | how to tune or extend later, imperative | `B/disks.nix:44` |
| `SEEALSO;` | 29 | related option, file, function or command; 2 are URLs | `F/disks.nix:78` |
| `TODO;` | 27 (+5 trailing) | open work, imperative, one line in most cases | `OL/tls-termination.nix:12` |
| `USAGE;` | 9 (+2 `USAGE:`) | example invocation; 10 of these 11 above tasks in `tasks.py` | `tasks.py:184` |
| `WORKAROUND;` | 6 | why an odd setting exists (4), command to make a value (1), numbered manual steps (1) | `F/web-security.nix:174`, `B/identity.nix:176` |
| `HINT;` | 4 | like `HELP;`, 2026 only | `F/remote-fs.nix:142` |
| `EXAMPLE;` | 3 | worked example | `OL/memory-handling.nix:72` |
| `WARNING;` | 2 | same text twice, certificate expiry | `F/identity.nix:61` |
| `HERE;` | 2 | place to add more | `flake/flake.nix:206` |
| `SOURCE;` | 1 | origin of copied configuration | `B/dns.nix:36` |
| one each | | `DOC;` `B/dns.nix:131`, `TEMP;` `D/configuration.nix:20`, `PR;` `D/configuration.nix:37`, `REMOVED;` `B/disks.nix:613`, `SECURITY;` `OL/web-cache.nix:143`, `PREREQUISITE;` `F/web-security.nix:155` | |
| `# DEBUG` | bare marker | value or disabled line that exists for debugging; mostly trailing, 4 times on its own line above a log setting | `B/dns.nix:34`, `B/tls-termination.nix:37` |

- Dated form `TAG(YYYY-MM-DD);`: 3 uses, 2 texts, since 2025-12. For a finding that may go stale. `B/database.nix:87`, `D/hardware-configuration.nix:12`
- No precedent: `FIXME`, `HACK`, `XXX`, `IMPORTANT;` (archive only), tags with a colon except the two `USAGE:` and the copied `Note:`.
- Tags may trail (11 full tags): `M/nix-config.nix:117`, `F/passwords.nix:68`.
- Inside generated config the same tags are used in the target's comment syntax: `F/remote-fs.nix:72` (rclone), `OL/web-cache.nix:42` (VCL), `OL/tls-termination.nix:139` (haproxy).
- **Order when stacked** (155 blocks have 2+ tags): no fixed order. Majority: opens with NOTE (66), ERROR (35) or WARN (29); closes with NOTE (43), REF (28) or HELP (23). REF and SEEALSO stand below the claim they support, HELP after the fact.
- **Separator before the next tag**: none in 250 cases, a bare `#` in 109. REF/SEEALSO/HINT/TODO nearly always direct; NOTE, WARN, ERROR, HELP often after a bare `#` when the topic changes.
- Several short facts of one kind repeat the tag per line instead of merging: `F/filesystems.nix:123-124` HELP twice, `B/filesystems.nix:58-60` NOTE twice.

## Tagged or untagged

- Untagged: imperative or noun phrase saying what the next line does. "Allow ..." is the most common opener (33 blocks). Also headings, pasted output, diagrams, command lead-ins, provenance ("Generated with", "Hardcoded upstream").
- NOTE when it adds a fact the reader could not infer. The border is loose: `F/passwords.nix:36` untagged beside `B/certificates.nix:25` NOTE. Never fail a comment for a missing or extra NOTE alone.
- WARN and ERROR: a trap or failure usually has the tag (majority, not counted). Untagged alternatives: capitals (`F/filesystems.nix:21`, `NC/all.nix:51`), plain prose (`M/smtprelay.nix:380-383`, a recent temporary workaround).
- Share of comment lines that open with a tag rose from 16% (2024 H1) to 38% (2026 H1).

## What is commented and what is not

- 27% of non-blank lines in the live `.nix` files are full-line comments. Densest: storage and memory tuning (`OL/memory-handling.nix` 57%, `B/disks.nix` 50%). Flat: wiring (`private-network.nix`, `vscode-server.nix`, `RM/default.nix` 0%), option-heavy modules (`M/smtprelay.nix` 4%, `M/facts.nix` 7%).
- Commented: tuning values, mount and CLI flags, upstream quirks, hardcoded couplings, security exceptions, group memberships, why a unit ordering is unusual.
- Left bare: `enable = true`, imports, domain names, ports in facts, systemd hardening lists, secret declarations, and all 21 inline `assert` guards.
- `mkForce`: 26 of 58 have an adjacent comment. Bare when obvious (host name, certificate domains).
- File header comment: 8 of 106 files. One line saying what it is (`B/certificates.nix:1`), origin (`flake/library/importers.nix:1`), or operator recipes (`OL/crowdsec/s02-immich-thumbnail-whitelist.nix:1-8`). Not expected.

## Placement and layout

- Above the line, same indentation. Inside an attrset the comment about the whole set is its first line: `B/filesystems.nix:33`.
- A list entry's comment goes above the entry or trails it: `F/remote-fs.nix:135`, `F/pictures.nix:484`.
- Trailing comments: units, enum values, defaults, flag purpose, commands a package provides (`F/pictures.nix:433`). Capital 195, lower 101. Line never exceeds 120 columns.
- A comment about something absent stands where it would be, usually last in the block or followed by an empty line: `B/dns.nix:262`, `F/pictures.nix:324`, `OL/web-cache.nix:383-386`.
- Bare `#` separates paragraphs (241 lines); 10 stand alone between settings as a visual gap (`B/disks.nix:339`).
- Width, lines without URL: 35% >80, 20% >100, 10% >120, 5% >130. He set `max_line_width = 130` in `home:221`. Flag above 130, not at 100.
- Banners: `# @@ Topic @@` heads long essays, 2024-12 to 2025 only (`B/disks.nix:141`). `## Topic` then `#` splits a multi-service file (`F/database.nix:21`). `## Section about X ##` in `M/nix-config.nix:55`. `## -- SOURCE --` inside an argument list (`F/remote-fs.nix:110`). `###` frame around a script preamble is a one-off (`F/pictures.nix:438-443`). Rows of `---` or `===`: no precedent.
- Lists: `#   - item`, indented two more columns per level (125 lines). Steps: `1.` numbered, command indented below the step (`B/identity.nix:177-185`).

## Voice

- Present tense, short declarative or imperative sentences. Technical and informal.
- Endings: one-line untagged 82% no period, one-line tagged 55% none and 30% `!`. Blocks of several sentences end in a period or `!` about half the time. Do not enforce final periods either way.
- Reasons: "because" (85), "due to" (20), "since" (20), "to <verb>", "=>". "so that", "hence" and "therefore" do not occur in his comments.
- First person for a judgement or doubt: `B/disks.nix:42`, `F/pictures.nix:292`, `OL/web-cache.nix:112`. "We" for the system or the setup: `B/hardware-configuration.nix:79`. "You" for the operator: `B/backup-landing.nix:26`.
- Doubt is written down: `(?)`, `(??)`, "not sure", "seems". `F/pictures.nix:166`, `OL/tls-termination.nix:254`
- Emphasis: `_word_` (74 lines), capitals (`NOT ATOMIC`, `MUST MATCH`), `!`. Markdown `**` once, `*x*` twice.
- `!` sometimes after a space (about 30): "To be backed up !". Habit, not required.
- `eg` and `aka` without dots (34, 28), `etc`, `iif` (2), `~` for about.
- Option and file names: bare, 'single' or "double" quoted. Backticks exist (28) but are not the norm.
- Contractions are normal. Jokes, emoji (4 own uses) and swearing occur; never ask for them.
- Typos are frequent. Not style.
- **Failures**: state what fails or what must hold, then the consequence or the way around. Literal log lines are pasted below, unedited: `F/pictures.nix:110-112`, `F/filesystems.nix:64-67`. Also without tag: `B/hardware-configuration.nix:13-18`.
- **Numbers**: derivations with conditions next to the value (`B/filesystems.nix:39-51`, `OL/memory-handling.nix:72-77`). No statement of the form "tested" or "measured"; nearest: `NC/01-fart/disks.nix:37`, `B/filesystems.nix:142`, `B/disks.nix:656` ("Imperatively discovered").
- **Procedures**: untagged lead-in ending in `;`, then numbered steps (`F/mail-server.nix:20-30`), or a lead-in and the bare command (`F/wiki.nix:44-45`).
- **Assumptions**: `WARN; Assumes ...` (`B/backup.nix:10`), `Assumes ...` (`B/filesystems.nix:93`), `Hardcoded upstream` above a literal another module owns (`B/web-security.nix:7`, 5 times), `WARN; Path hardcoded in tasks.py !` (`NC/01-fart/disks.nix:47`).
- **Removal conditions**: "TODO; Remove when v1.35.0 lands in nixpkgs" (`F/passwords.nix:195`), "Workaround can be removed when PR below is merged." (`M/crowdsec/firewall-bouncer.nix:47`).
- History of a change is almost never told. Exceptions: `B/disks.nix:609-613`, `F/remote-fs.nix:145`.

## Commented-out code

- Kept in place, about 160 lines. **majority** has a reason: a tag or sentence above (`OL/monitor.nix:161-162`, `F/wiki.nix:94-95`) or a trailing one (`F/pictures.nix:233`, `F/backup.nix:144`).
- Debug toggles stand above the live value with `# DEBUG` (`F/passwords.nix:52-53`).
- Bare without reason: unused upstream options as a menu (`F/web-security.nix:76-78`, `F/wiki.nix:55-61`), disabled imports (`B/configuration.nix:19`).
- `REMOVED;` is a one-off.

## Option descriptions and messages

- **firm** Options carry a `description`: 52 of 54 `mkOption`. The two without are containers whose suboptions are described (`M/smtprelay.nix:46,73`); one description is empty (`M/facts.nix:36`). 54 option descriptions including overrides on `mkEnableOption`: 30 are one line, 51 at most five lines, longest 11.
- One-liner: noun phrase, no period in 18 of 23 quoted ones. `M/filesystem.nix:19`, `M/facts.nix:117`. Longer: `''` block of full sentences ending in a period or `!` (28 of 30), reason or warning after an empty line (`M/smtprelay.nix:51-56`).
- Links as prose: "See <url> for details." `M/crowdsec/crowdsec-service.nix:59`. Tags in 3 of 54: `M/facts.nix:51-53` (NOTE, REF), `M/nix-config.nix:29` (`WARNING;`), `M/smtprelay.nix:141` (`WARNING:`). Never `WARN;`.
- `mkEnableOption`: 8 of 10 noun phrase that completes "Whether to enable ..." (`M/vscode-server.nix:15`). The two starting with "Enable" read double (`M/filesystem.nix:15`, `M/internationalisation.nix:7`); don't copy.
- Unit `description`: short, no period in most (`F/pictures.nix:416`).
- Assertion messages, 4 of 4: problem first, then the fix naming the option. "To fix this, set option ..." `RM/initrd-ssh.nix:9-12`, "To fix this issue, enable ..." `M/crowdsec/crowdsec-service.nix:137-140`, "Set one at '...'." `M/sops-secrets.nix:26-29`, `M/filesystem.nix:27-30`. Same shape in `tasks.py:201-204`.
- Printed messages: plain sentences, progress ends in `..` (`tasks.py:215`), no semicolon lead-ins. Tag only as `WARNING;` and `HINT;` (`NC/01-fart/configuration.nix:62`, `B/backup-landing.nix:86`). Shell errors are lower case to stderr (`M/crowdsec/lapi-setup.sh:30`).
- Help: every one of 14 tasks in `tasks.py` has a docstring, 1-6 lines, no tags; none of 9 helpers has one. `# USAGE; invoke ...` above 10 of 14. Two paragraphs at most: `tasks.py:327-334`.

## Agent traits with no precedent

Searched with `git grep -P <pattern> e786e27` in all nix, py, sh, yaml, ps1, md and `.archive` files except `library/network.nix`; "live" = without `archive/`.

| Trait | Live hits |
|---|---|
| em or en dash, Unicode arrows, `…`, curly quotes | 0 (1 dash and 1 curly quote in archive) |
| `e.g.` / `i.e.` with dots | 0 |
| "Note that", "This ensures/guarantees" | 0 |
| "so that" | 0 in his comments (2 in `resilio.nix`) |
| "hence", "therefore" | 0 |
| "deliberately", "invariant", "idempotent", "graceful", "load-bearing", "seamless", "leverage" | 0 |
| "fail closed / open / fast / loud / safe" | 0 |
| `#1234` issue shorthand | 0, full URLs instead |
| "Step 1", `§` | 0 |
| "tested", "verified", "measured" as a claim | 0 |
| "ensure" opening | 2 (`F/remote-builder.nix:15`, `flake/packages/bootstrap.nix:45`): rare, not wrong |
| "previously", "no longer", "anymore" about a change | 1 (`B/disks.nix:609`) |
| comments on `assert` guards | 0 of 21 |

"Intentionally" exists once (`D/zfs.nix:62`), "rather than" 3 times. Absence is a sign, not a proof: say "no precedent", never "forbidden".

## Recent versus older

- Same grammar since the first commit (`NOTE;`, `REF;` in 966bc1f). WARN and ERROR since 2024-02, HELP 2024-04, SEEALSO 2024-08, dated form 2025-12, HINT 2026-01.
- 2026 writes more tags (38%) and more `!` (15% of lines, 9% in 2025), more first person, no new `HELP;` (HINT or NOTE instead `[INFERENCE]`), no new `@@` essays. Longest 2024-25 block 105 lines (`B/disks.nix:119`), longest block touched in 2026 19 lines (`OL/tls-termination.nix:244`).
- Best recent models: `OL/web-cache.nix:335-340` (2026-07), `F/remote-fs.nix:33-42` (2026-03), `F/pictures.nix:380-385` (2026-03), `D/hardware-configuration.nix:12` (2026-07).

## Exemplars (verbatim)

- Plain: `F/remote-builder.nix:20` "Avoid TOFU MITM with github by providing their public key here."
- Plain: `NC/01-fart/configuration.nix:15` "Slows down write operations considerably"
- NOTE: `B/mail-transfer.nix:36` "NOTE; All destinations lead to adminaddr"
- NOTE with reason: `B/certificates.nix:25` "NOTE; Certificate split to limit eavesdropping by proxy"
- WARN: `B/pictures-provision.nix:103` "WARN; Do not allow Immich to make changes to external libraries"
- WARN coupling: `RM/initrd-ssh.nix:40` "WARN; Port must be the same as defined in tasks.py:unlock()!"
- WARN marker: `F/passwords.nix:12` "WARN; To be backed up !"
- ERROR unsupported: `B/identity.nix:277` "ERROR; Bookstack only accepts RS256 signing algorithm"
- ERROR requirement: `F/remote-fs.nix:33` "ERROR; Must fix user-id of 'immich' because rclone only accepts numeric values as argument!"
- ERROR failed approach: `OL/web-cache.nix:5` "ERROR; Varnish verifies upstream IP reachability.. during build time :/"
- HELP: `B/disks.nix:44` "HELP; Re-enable prefetch on system with fast pools (like full ssd-array)"
- SEEALSO: `M/flake.nix:6` "SEEALSO; systemd.tmpfiles.rules below"
- TODO: `F/remote-fs.nix:88` "TODO; Only set attribute once per target location (init pattern)"
- Command: `F/wiki.nix:44` "Generate key using;"
- Trailing: `F/backup.nix:122` "Don't touch source until transfer completes"
- Trailing unit: `B/backup.nix:57` "7 days @ 15 mins rate"
- Script: `F/pictures.nix:390` "NOTE; Script must run as immich user!"
- Doubt: `OL/web-cache.nix:112` "I'm not sure if/how this can be fixed."
- Enable option: `M/vscode-server.nix:15` "vscode server compatibility"
- Assertion: `RM/initrd-ssh.nix:11` "To fix this, set option `boot.initrd.systemd.enable = true`."

## Traps

- Long duplicated blocks (media recordsize, memory handling, postgres notes) are one piece of evidence, not two or three.
- Comments may be wrong about the code: `B/dns.nix:212` says 200, the value is 100. Flag such mismatches, don't copy them.
- "See note above." four times in `F/backup.nix:163,170,177,184` is his, but the user's lesson argues against filler.

## Corrections to `nix-style-oracle.md`

Did not hold:
- "`mkEnableOption` = one-line noun phrase (13 of 13)": 8 of 10, without `haproxy.nix`.
- "docstring on all 12 tasks": 14 tasks, all with docstring; `USAGE` on 10 is right.
- "114 descriptions, 84 one-line, 111 <= 5 lines; 3 of 114 tagged": not reproducible. 54 option descriptions, 30, 51, and 3 tagged.
- "Journal line under ERROR; is a firm habit": an accepted form, but only 6 of 98 unique ERROR texts quote or lead into a message, and logs also appear untagged.
- "ERROR; puts the failing approach first": too narrow, 22 of 98 open with or contain a requirement (must, do not).
- "file headers included (`flake/flake.nix:145-185`)": that block sits above an attribute. The header precedent is `OL/crowdsec/s02-immich-thumbnail-whitelist.nix:1-8`.
- "138 direct vs 84" bare separators: now 250 vs 109 in the wider corpus, same direction.
- "hardware-configuration.nix: not house style": hand-written here.
- "599 upper vs 32 lower" after the tag: 620 vs 62, and the lower ones are identifiers.
- "`###` banner one-off", "no environment-variable blocks", "WORKAROUND is not mainly numbered steps", "tags never in docstrings", "`See <url>` in descriptions", dated tag 3 uses, mostly short blocks: confirmed.
- `reference/code-style-bert-proesmans-nix.md`: "every mkForce gets a comment" (26 of 58) and "`# DEBUG` always ends a value line" are wrong.
- Not carried over: one agent's "voice rule" that the actor must be named instead of passive. Passive voice is common in `nix` (`F/remote-fs.nix:106`), and no user decision is recorded for it.

## Corrections to this ledger

- 2027-01-01, `M/haproxy.nix`: I had called lines 1-5, 31 and 39 citable and counted the file. Now excluded, all counts redone.
- Same cause, a wrong finding: "many options have no description" rested only on that file (48 of its 53). Without it, describing options is firm.

## Request log

- 2027-01-01, Main: pre-warming. Ledger created, no style question asked.
- 2027-01-01, Main (via CodeStyleOracle): is `M/haproxy.nix` copied and unused? Verdict: unused holds, since 2025-12-18; "copied" is more exactly adapted and rewritten. Excluded. Evidence: `git grep services.proesmans.haproxy`, 782bb09, 0b43c20, aad5627, both source files fetched at their pinned commits.
