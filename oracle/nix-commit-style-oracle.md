# Ledger of CommitStyleOracle: how commits in /srv/projects/nix are written and split

## Role and evidence rules
- Only answer requests from other agents. Never edit, stage, commit or run git that changes anything, in either repository; refuse in one sentence and offer a verdict. This file is the only one I write.
- Every claim comes from `nix` itself. This ledger and `experimental-nix/reference/*style*.md` are leads: open the cited commit again (`git -C /srv/projects/nix show --stat <hash>`) before each answer.
- Rank: firm / majority / minority or one-off / no precedent. Mark inference as `[INFERENCE]`. Recent hand-written commits win over old ones.
- Per item: verdict, rank, hashes, smallest wording that fits. Name what was not checked.
- Code: CodeStyleOracle. Comments and option descriptions: CommentStyleOracle.

## Snapshot and coverage
- Verified 2027-01-01 at `nix` main e786e27 (2026-09-12): 801 commits, 0 merges, since 2023-12-12. 797 by Bert Proesmans (3 identities), 4 by github-actions[bot] (f90f910, 53b1afd, 18bf97b, a228cf1). Statistics below exclude the bot.
- Read in full: all 801 subjects with their sizes, and all 33 human bodies.
- Read message next to diff: about 150 commits, two thirds from 2025-07 or later. Large diffs only by `--stat` and their first 20 to 55 lines.
- Only searched, or only seen by size: the other diffs. Encrypted files not opened.
- `origin/test`: two commits from 2024-03-03 (efc2427, 26b05bb `test`) branching off at ce023d3. efc2427 is the earlier version of 66f335b. Nothing new about style.
- No written commit rules in the repository. One author and nothing enforced, so "firm" means "no counterexample found", not "he decided this".

## Which period to weight
| Period | Commits | Median / p90 length | `-ed` opener | Bodies | Median changed lines |
|---|---|---|---|---|---|
| up to 2024-06 | 78 | 38.5 / 57 | 39 | 12 | 36.5 |
| 2024H2 | 142 | 32 / 53 | 61 | 12 | 53 |
| 2025H1 | 134 | 31 / 52 | 10 | 5 | 36 |
| 2025H2 | 266 | 33 / 51 | 7 | 0 | 31 |
| 2026 | 177 | 35 / 55 | 2 | 4 | 13 |

- Use 2025-07 and later (443 commits) for subjects and splitting; 2026 decides ties.
- For bodies only the four of 2026 count as current: 7e5993e, 12bd21d, 36f7812, 9167f2c.
- Trend: imperative since 2024-09-29, no bulleted bodies since 2025-02, smaller commits, no `Finish` in 2026.

## Subject
| Topic | Finding | Rank | Evidence |
|---|---|---|---|
| Form | One plain phrase, no type or scope prefix | firm | 0/797 match `^[\w./-]+: `. The only colon is in a path: 4f1c668 |
| Mood | Imperative | majority | 9 `-ed` openers in 443 since 2025-07; last two f6cae08, 0d85c11 |
| Noun phrase instead of a verb | Accepted | minority | e786e27, 72882ef, c30949e, 631ab06, 6d43643, e97d0ef |
| Case | Sentence case | majority | 2026: 14/177 lowercase, 11 of them lock updates; others 5c58483, 688e5e5, 7ac5cea |
| End | No period | firm | 4/797 end in one: 4f2fd3a, 2486f21, 2fa78e3, 9167f2c. `!` only in 2024 |
| Length | About 5 words; over 50 characters in 29/177 of 2026 | majority | max 102. 15/797 over 72, in 2026: 2eda05a, c92f755, cc5c57d, 0d0a662 |
| Long subject | Carries the reason or the exact fault | habit | c92f755 and 0d0a662 (`because`), 2eda05a (`to not depend on ...`), d5059f1 |
| Articles | Left out | majority | the/a/an in 6/443 since 2025-07, 3/177 in 2026 (2eda05a, c92f755, 855931e) |
| Commas | None | firm in 2026 | 0/177 in 2026, 3/443 since 2025-07 |
| `and` | Rare, joins two objects of one change | minority | 19/443 since 2025-07; 39b06e7, cae3981. Two separate actions: 78fde00 |
| `+` and `/` | Used as short joiners | minority | fe06379, 600d203, f760c14, aa932ef |
| Parentheses | Short qualifier or reason at the end | minority | c2f45f3 `(broken)`, 339fdca `(again)`, 4efce38, 4365262 |
| File names | Not in subjects | firm | 2/797, none since 2025-07. Module, service or feature is named instead: fa8fda4 |
| Backticks, `#N`, trailers, emoji | Absent | firm | 0/797 each, bodies included. One issue link: 42cb10c |

What makes it specific enough: the service or part, what changes, and the host when it matters. Values, option names and the method stay in the diff: c908edf (1w to 2w), c30949e, abd3ba5, 731d555.
Vague subjects also exist after 2024 (`Tweak a bit` df9aab4, `Additional users` a8e80d7, `Little cleanup` 5d5c255, `More fact fixes` 9b6023b). Precedent, not a model.

### Hosts and services
- `on <host>` in lowercase, last: 93/443 since 2025-07 end in a host name. 0a11539, 731d555, 6a5b7a9, 2111e87.
- `on host buddy` also occurs (99979c1, df3ba94), and `Freddy` with a capital 6 times in late 2025, never in 2026. Plain lowercase without `host` is the current form. The `development` machine is usually `development host` (84497f3, 631ab06).
- Groups are named together: `fart hosts` 2bf2866, `all hosts` 9a0199b, `loadbalancer` abe3e06.
- A change in a shared module or profile names the service, not every host: c908edf, 199894d, 24b9ea8.
- Services lowercase, in everyday words: `pictures service`, `password manager` (9880f7e), `immich`. Counts since 2025-07: immich 49 to 1, varnish 17 to 0, haproxy 18 to 5.
- Direction words: `from` 0a11539, `to` 84497f3, `for` 24b9ea8, `into` adc8e14.

## Openers and what they mean
First words of all 797: Add 63, Fix 63, WIP 61, Iterate 54, Added 23, Finish 23, Update 20, Setup 16, Tweak 16, Disable 15, Enable 14, Cleanup 14, Remove 13, Move 12.

| Opener | Meaning | Exemplars |
|---|---|---|
| `Setup X on <host>` | New service or capability on a host. Written `Setup`, never `Set up` (0/797) | 2111e87, 38cf844, b4e28f5, 849b8b5, 3468448 |
| `Prepare ...` | Groundwork that does not run the thing yet | 47ad750, 1f340a3, 99979c1, fc71324 |
| `Add X` / `Additional X` | New option, package, key, rule, file or note | 5f707c8, 133b113, cc5c57d, 2a0268a |
| `Fix X` | Repair. X is the broken part or the symptom, often `missing ...` | part: 8a5d199, 67d5711. symptom: 7e5993e, a357a99, d5059f1. missing: be81fd2, f42d638 |
| `Iterate on X` | Another round on something that works, no single headline change | 39b06e7, 220b830, c33d829, e1e5d20 |
| `Tweak X` | Small adjustment of values or order | 199894d, 5df5b02, 969d1a2 |
| `Increase` / `Decrease X` | One value in one direction | c908edf, e21106c, 3abf7d7 |
| `Disable` / `Enable X` | Switch off or on | d71cf14, 9880f7e, 731d555, bacf64c |
| `Reactivate`, `Re-enable`, `Re-add`, `again` | Something that was there before | b2422c7, e40fd3c, a892702, 165556a |
| `Remove X from/on <host>` | No longer in use, usually deleted. 00f0048 moves the file to `archive/` all the same | f76cae6, 0a11539, ee57937, 232c08d |
| `Archive X` | Kept but out of use: moved to `archive/` or a `wip-*.nix` file, or flagged archived | e20f52f, 36a1ee5, 5f300ad, a2d16ca |
| `Move X into/to Y` | Relocation, adapted as needed | 2aa7e5b, 40e04c4, 8452913, aad5627 |
| `Cleanup X` | Dead or leftover configuration. One word (22 to 1 over `Clean up`) | 7082b9c, 5188326, 37346ba |
| `Upgrade`/`Downgrade`/`Migrate X to <version>` | Version of one package | 5e00e59, fb7f8d9, 0d0a662, e4b2cae. Version left out: 9001382 |
| `Test` / `Experiment` | The attempt itself is the work | 34bb1ee, f8d07b0, e8ba247 |
| `WIP X` | Unfinished, no colon | f0c0631, 600d203, db1109f, adc8e14 |

No precedent as opener or word (`git log --author=Proesmans`, subject and body, 0/797): refactor, ensure, leverage, utilize, comprehensive.
Rare, one or two uses each: Introduce ee01a93, Simplify c579609, Consolidate 630f6d7, Unify 1e69e89, Improve 7992b0d, Let 8b1a730, Document de0f896.

## Body
- Rare, firm: 33/797, 4/443 since 2025-07, all four in 2026.
- It follows from a cause the diff cannot show, not from size. All 47 commits of 200 or more changed lines since 2025-07 have none. The four bodies sit on changes of 4 to 58 lines.
- A fix does not call for one by itself: 1 of 42 `Fix` commits since 2025-07 has a body (7e5993e).
- Order: how the system behaves, why that is a problem, then what was done or the result. 7e5993e, 36f7812. Reason first, action last: 12bd21d.
- Shape in 2026: prose, 22 to 94 words, 4 to 11 lines, at most 72 columns, no bullets, headings or markdown. One paragraph; 9167f2c has a second one for the credit.
- Before 2026 the lines were not wrapped (194 columns in 2cbcc7e). Bullets: 15/33 bodies, last 5709fa2 (2025-02). Old style, do not copy.
- Left out: lists of files and side edits. 12bd21d also corrects a broken ALPN value (`h2http/1.1`) and 36f7812 removes a listener and turns logging on; neither says so.
- Doubt and failure may be said plainly: c57459b, 2fa78e3, 2cbcc7e (all 2025H1). Borrowed code is credited in one line: 9167f2c.

Two current bodies, verbatim (the typo is his):
```
7e5993e Fix kanidm restarting after rebuild every time

The provisioning file refers to assets from the flake documentation.
Every change to the flake code changes the fixed output derivation hash
of the entire repo, which means the nix-store path to the
documentation files changes on every rebuild.
An abstracted path through /var/documentation is created that links into
the flake documentation folder. This symlink is still updated on every
rebuild, but the kanidm config remains stable because the provisioning
file now references the stable/non-changing /var/documentation path for
its icons.
Because all hashes remain stable, the kanidm service is not restarted
on every rebuild.

36f7812 Split freddy backends in haproxy

Split required because websocket http frames could be either h1/h2,
whiel on the same backend varnish pushes http1 frames. Connection reuse
happens and the h1 or h2 multiplexer of the upstream connection could
get an http frame of the other version. This causes spurious request
failures while browsing the immich web interface.
```

## Message against code comment
- The reason normally goes in a comment at the line, and the subject only names the change. 310 of 410 commits touching `*.nix` or `*.py` since 2025-07 add a line with a comment (moved and commented-out lines counted too); 4 have a body.
- Examples without a body: d5059f1 (ERROR at the permission), c2f45f3 (dated ERROR), 38d3778 (kernel log pasted), df3ba94 (WARN and NOTE), e8d3b6a (REF and removal condition), 0f80ea9.
- A body appears when the cause lies in how several parts work together, so no single line is the place to explain it: 7e5993e, 36f7812, 12bd21d `[INFERENCE]`. 36f7812 also keeps a short ERROR at the line, so some overlap is fine.
- Commits that only change comments say so: `Add note` d244f8a, `Add ... note` 023deb1, `Leave comment` 46c30b7, `Update comment` ad59a54, `Clarify` f1a9d60. No settled form. Trap: `Add documentation` b661e27 also raises a memory limit.

## Recurring kinds
- New host: `Add new ARM host freddy` d192f1b holds the skeleton (host list, disks, facts, hardware, keys); services follow in own commits. Older: a7f1263 `WIP new host on oracle cloud`. 01-fart was built in steps: 882574a, 92e23af, af825c0, 7dc5197; copied in bbc17b7. Revived: f3b7aed.
- New service: one commit with the service file, its import, certificate names and the matching edit on the other host (2111e87: 4 files, +333). Database 38cf844, storage adc8e14, load balancing 13373ad and tuning 5df5b02 are separate commits, mostly the same day.
- Lock update: `nix flake update` 18, `Nix flake update` 9, variants such as `Flake update` 6946085. Never a body by hand. Reason in the subject if there is one: 4efce38.
- Formatting: `Invoke format` 0fca8d6, 221fc2b; `Nix fmt` 3d36a0e; one file `Format smtprelay module` fa8fda4. No settled form. Includes what the formatter removes, such as unused arguments.
- WIP series: the same or nearly the same subject repeats (e1afeff, 4e32b78, a2b98ee, 2e75d26). Follow-up until 2025-12: `Finish X` (200ba50, 36220d4, 709a4a8, a48a5e3), once `RC` (1189344). In 2026 no `Finish` at all: work continues as `Iterate`/`Tweak` (73c5da8, c15bbb6), or is moved or archived (5dada14, 5f300ad). f0c0631 has no follow-up. 10/177 commits of 2026 contain WIP.

### Verbatim subjects per kind
- New host: d192f1b `Add new ARM host freddy`; f3b7aed `Revive 02-fart`
- New service: 2111e87 `Setup immich on freddy`; 38cf844 `Setup postgres database on freddy`; b4e28f5 `Setup gatus on 01-fart`
- Preparation: 47ad750 `Prepare for vaultwarden password manager`; 99979c1 `Prepare landing zfs snapshots on host buddy`
- Fix: a357a99 `Fix crowdsec service crashing on freddy`; abd3ba5 `Fix bookstack revision limit variable misinterpretation`; 8a5d199 `Fix vaultwarden patch`
- Workaround: e8d3b6a `Add workaround for crowdsec-firewall-bouncer not bouncing`
- Tweak: 199894d `Tweak varnish health polling`; c908edf `Increase cache grace time for immich media assets`
- Iteration: 220b830 `Iterate on immich cache`; e1e5d20 `Iterate on varnish caching config again`
- Disable, enable: c2f45f3 `Disable KVM on development host (broken)`; 9a0199b `Disable mutable users on all hosts`; 731d555 `Enable mDNS I/O on buddy`
- Remove, archive: 0a11539 `Remove kernel package override on buddy`; e20f52f `Archive oauth2 proxy`; 5f300ad `Archive WIP for hyprland`
- Move, refactor: 2aa7e5b `Move frontend loadbalancing of 01-fart into profile`; 06ad7d1 `Apply profile remote-machine to fart hosts`; 36f7812 `Split freddy backends in haproxy`
- Version: 0d0a662 `Downgrade quarto to v1.9.16 because pandoc dependency isn't recent enough`
- Lock update: 1139299 `nix flake update`; 4efce38 `Nix flake update (for haproxy bump)`; f0d6e3a `Nix flake update + fix warnings`; repair after it 96cdc47 `Post flake update fixes`
- Formatting: 0fca8d6 `Invoke format`; fa8fda4 `Format smtprelay module`
- WIP and follow-up: 571750d `WIP move from crowdsec-kampka to crowdsec-nixpkgs`, then 36220d4 `Finish crowdsec-nixpkgs move`; 69c745b `WIP sftp remotefs`, then 73c5da8 `Iterate on rclone sftp network mounting`

## How work is split
- Firm enough: one topic per commit. 2026: median 13 changed lines, 114/177 touch one file, p90 is 3 files.
- One topic over several hosts is one commit: 9a0199b, 9a620d7, 232c08d, b2b2c2e, 6d43643. 61/443 since 2025-07 touch more than one host.
- Several commits on a topic in one evening stay separate; nothing is made to look like one clean change. Snapshot schedules 2026-02-21: 0391f1a, e336f49, ebca633, then b6c89f7. Immich 2026-03-01: cc5c57d, 2d366ec, 81df9ae, 165556a.
- Lock updates are apart, majority: 24 of 29 since 2025-07 change only `flake.lock`, 4 also `flake.nix` inputs (0356967, f02eaf7, bfe2ca3, 70b6073), 1 also fixes code and says so (f0d6e3a).
- Repairs after a lock update follow as own commits: b2b2c2e, 995827a, 4b7a71d, 399fe21, 96cdc47. Related package upgrades too: 9001382.
- Repository-wide formatting is apart: 9 commits since 2025-07, one mixes in cleanup and says so (b8b69ae). Best example: 24b9ea8 adds a `let` without re-indenting, fa8fda4 re-indents right after.
- Small restyling of the lines around a change is not split off: 731d555, 88be2a0.
- Moves: pure renames alone (e20f52f, 36a1ee5) or with their import lines (2aa7e5b), then the second user (b4051dd, 06ad7d1). A move with adaptation in one commit is also normal (8452913).
- Preparation before the switch: 47ad750 then b2faad8 then f763071; 06a137a; d71cf14.
- Large commits exist but are rare: 3 of 797 add 1000 lines or more (c294dd6, e483e28, a855b5c), only the formatter switch a855b5c after 2024.
- Trap: a subject does not promise completeness. 5e00e59 also disables web-security on buddy and 96cdc47 archives an announcement. Describe this as what happens, not as advice.

## Traits of agent messages with no precedent here
Counted over subject and body of the 797 human commits, case-insensitive; 2027-01-01.

| Trait | Search | Hits |
|---|---|---|
| Conventional or scope prefix | `^(feat\|fix\|chore\|...)(\(.*\))?!?:` and `^[\w./-]+: ` on subjects | 0 |
| Co-author, sign-off, review trailers | `^[\w-]+-by:` | 0 |
| Backticks around names | `` ` `` | 0 |
| Markdown headings, `*` bullets, numbered lists | `^#+ `, `^\* `, `^\d+\. ` | 0 |
| Section labels | `^(why\|what\|changes\|summary\|testing\|note):` | 0 |
| "this commit/change/patch" | `this (commit\|change\|patch)` | 0 |
| Before and after contrast | `no longer\|previously` | 0 |
| Polished verbs | `refactor\|ensur\|leverag\|utiliz\|comprehensive\|seamless` | 0 |
| Report of passed or missing tests | `tests? pass\|all tests\|verified\|untested\|not tested` | 0 |
| Semicolon, `&`, long dash, emoji in the subject | `;`, `&`, `[^\x00-\x7f]` | 0 |
| Possessives such as "its own" in the subject | `\b(its\|own)\b` | 0 |
| List of three with "and" in the subject | `\w+, \w+ and \w+` | 0 |

Not absent, so no argument on their own: `instead of` (2486f21, a971f63), `now` (5 bodies, e.g. 7e5993e), `without` (43182a0, 243bf57), `because` (c92f755), `properly` (9f616f7), `robustness` (7992b0d), file names in old bodies (5c459ab).
Full grammar with articles and a body on routine changes are also unusual here, see the tables above.

## Decisions by the user himself
These outrank what I observed in `nix`.
- Seen in the session of Main, 2027-01-01: oracles only answer requests from other agents, prove facts from the `nix` source, keep a ledger, and never refactor or do other code work.
- Reported by agent 935 in the log below, not seen by me:
  - The WIP prefix stays on unfinished commits in experimental-nix (Q1, Q11).
  - Fixes are folded into the commits they belong to (Q8).
  - `fetch` gets its own commit and the nginx video cache is gone (Q9; how much of this was his wording is unknown).
  - `restrict` is set per ssh key, not through a general option (Q12).
  - Terminals stay available on all hosts (Q12). This replaces "devlin is the only exception to `restrict`" (Q11).

## Corrections to this ledger, 2027-01-01
- "Issue references absent": one exists, a sops-nix issue link in the body of 42cb10c. `#N` is absent.
- "`WIP` is closed by `Finish`": true until 2025-12 (last 9ae1b33), not once in 2026.
- "`dump`, `More fixes` and such only in 2024": right for those words, but vague subjects continue later (df9aab4, a8e80d7, 9b6023b).
- Median length is 34 without the bot, 33 was over all commits. `-ed` openers are 61 and 10 in 2024H2 and 2025H1 by my pattern `^(WIP )?\w+ed\b` plus Broke/Put, not 60 and 9.
- "Body wrapped at 72 explaining why" holds for 2026 only.
- Q1, Q2 and Q14 were partly too strong; marked at those entries.
- All other baseline rows and every `nix` hash cited in the log were checked and hold.

## Waiting for review: experimental-nix, origin/main..development (13 commits, tip 447cf9c, seen 2027-01-01)
Not judged yet. Check the range again before answering.
- 447cf9c WIP Add documentation on zswap and writing styles
- b0a38d4 WIP link $EDITOR to vscode client
- d27ee8b WIP  hit token limits
- 98ce0a2 WIP Setup gale as remote builder
- 9144b91 WIP Add disk unlock through Discord for buddy and beta
- 034131d WIP Prepare buddy and beta for immich backups
- 16611fb WIP Setup nginx and crowdsec on gale
- d857f4e WIP Setup immich on gale
- 22aec0e WIP Add tailnet module
- 5776bd5 WIP Add new OCI hosts toot, poot and gale
- 7ba9d8a WIP Add new host buddy
- ee3ef6f WIP Setup encrypted storage on beta
- b7a03f0 WIP Add health gate and Discord notifications

Commits from the old log that now sit in origin/main, matched by topic `[INFERENCE]`, their content was not compared: secrets 4850d7d, key pairs 8358d47, signing 73d3260, update script c9f142b, omp on nous 76270a3. In the range: immich d857f4e. No commit found by subject for the sudo helper fix, `restrict`, `fetch` and the SetCredentialEncrypted note.

## Questions answered
Entry format: date, question, answer, commits cited, corrections to earlier answers.

### Q1, 2026-12-26, agent 935 (session on /srv/projects/experimental-nix, branch development)
Asked: judge six messages 0279acb..d9edfa3 against nix style, rewrite them, say how long is too long, and correct their reference/commit-style-bert-proesmans-nix.md. WIP prefix: see the user's decisions.

Answered:
- Body length: longest prose 94 words/11 lines (7e5993e), longest of any kind 112 (8085454, bullets). Aim <=95 words. Theirs ran 56-179.
- Paragraphs: 30/33 human bodies are one; exceptions 9167f2c, c57459b, 66f335b.
- Message = why the commit exists + what the reader must do. Comment = what stays true for whoever edits the line later.
- Bug fixes: `Fix <what goes wrong>` (7e5993e, a357a99). New tool: say its purpose (ab47034).
  - Corrected 2027-01-01: that is one of three shapes for a fix, see the opener table. Most `Fix` subjects name the broken part.
- Backticks: 0/801.
- Subjects proposed: Move host secrets into the system generation / Generate secrets owned by this repository (kept) / Fix builder running code as root through the sudo helpers / Sign nix builds on builder / Add update.nu to update installed hosts / Trust the generated signing key of builder (kept).
- Factual problems flagged: 0279acb ("removed" values, "one thing", restartUnits dropped silently), b89bca0 (unused inheritEnv, silent ssh quoting change, clevis reason only in message), 22dddb2 (builder does not build without the key), 61f3fe7 ("no way"), d9edfa3 (rotation end contradicts builder/default.nix).
- Their reference: bodies are 4% of non-trivial commits, not 10% (1% since 2025-07); 15/33 bodies are bulleted (last 5709fa2); `flake.lock: Update` is only the bot; verb share 33%, not 45%.

Limits: later commits (HEAD 02a7217) not reviewed; nix-daemon start order was inferred, not tested.
Open: facts may change; recheck new hashes before repeating any of this.

### Q2, 2026-12-26, agent 935: commit 02a7217 "WIP: Run Immich on gale with its media on buddy"
Asked: same review as Q1, and does nix record what was tested in messages or elsewhere?

Answered:
- Tests: 0/797 human messages list what passed. Testing shows up as the work itself in subjects (34bb1ee, e1afeff, 17489f5); failures and doubts in bodies (c57459b, 2fa78e3, 2cbcc7e). Otherwise in comments: freddy/pictures.nix:253 and :284, development/hardware-configuration.nix:12, buddy/filesystems.nix:142. No active NixOS tests.
- Advice: one "untested" sentence may stay; passed tests go to their reference/ folder (their convention, 55abdbe), not the message.
- New service on a host: `Setup X on <host>` (2111e87, 38cf844, b4e28f5, 849b8b5).
- Size: only 3 commits add >=1000 lines (a855b5c, e483e28, c294dd6). Immich on freddy was split: 0beba9a, adc8e14, 2111e87, 38cf844, cc5c57d.
  - Corrected 2027-01-01: 0beba9a is from 2025-10, three months before immich, and not part of that split. Better: adc8e14, 2111e87, 13373ad, 38cf844, 5df5b02.
  - Corrected 2027-01-01: a sentence on what is untested has no precedent in nix messages (0/797). It was advice, not nix style.
- Flagged: 147 words; lines up to 79; "single rclone mount" is wrong (two); missing secret values mean neither host builds.
- Subject proposed: Setup Immich on gale with its media on buddy.

Update to Q1: 02a7217 is now reviewed; the commits between d9edfa3 and 02a7217 are not.

### Q3, 2026-12-26, agents 935/SigningTrust, 935/SecretsModule, 935/UpdateScript
Asked: check changed message text for 22dddb2, d9edfa3, 0279acb, 58a3ea8, 61f3fe7, against uncommitted edits on 02a7217. Also: does the secrets `path` option need a line in 02a7217?

Answered:
- Their new claims match the code. New full versions sent for all five.
- A supporting option gets no line in a service commit; if it is the point it gets its own commit (6a33dd1).
- Call order inside a script (pre-switch checks) belongs in the comment, not the message.
- 58a3ea8 subject now: Generate key pairs owned by this repository. Other proposed subjects unchanged.
- `path` option must move to 22dddb2 or earlier, because builder uses it for signing.

Corrections to earlier answers:
- Q1, 0279acb: my "push-host-key before its first secret" was wrong. Order is update, push-host-key, then update again or reboot.
- Q1, 22dddb2: nix-daemon no longer depends on the secret unit; builds fail instead while the key is missing (inferred, not tested).
- Q1, b89bca0: inheritEnv is removed; the clevis reason is now a comment.
- Q1, d9edfa3: rotation end now agrees with builder/default.nix.
- Q2, 02a7217: "single rclone mount" is now true; the known_hosts sentence is now false; test claims need a new run.

State: edits were uncommitted. Recheck once they are folded into new hashes.

### Q4, 2026-12-26, agent 935/SudoHelpers: changed text for b89bca0 (uncommitted edits on 02a7217)
Asked: is the replacement text right, and does it belong in the message?

Answered:
- A hole introduced by the same commit is not reported as fixed (`open /dev/stdin`; the parent used `^cat`). Holes older than the branch are: tang-arm `o> /dev/stderr` (624434f), PATH of builder, keyslot listing.
- Keyslot bug: own commit, cause in the body (7e5993e). Subject: Fix rebind of the keys volume removing the old keyslot.
- Test evidence goes to their reference/ folder, not the message (same as Q2).
- The boot-system.nu stdin fix belongs in 61f3fe7.
- Checked: clevis 24 `clevis luks list` exits 0 on LUKS2 without clevis keyslots, so the first bind still works.

Supersedes the b89bca0 body from Q1: it lacked the tang-arm hole and named clevis-luks instead of curl and awk.

### Q5, 2026-12-26, agent 935/DeployScript: push-host-key sentence in 0279acb
Asked: shorter wording, or drop it because the comment in `main push-host-key` has the steps?

Answered: keep it, because the reader must act on it; reason and steps stay in the comment. Same sentence as in Q3: "A host installed before this needs an update, push-host-key, and another update or a reboot before its secrets work."

### Q6, 2026-12-26, agent 935/PictureProxy: testing sentence in 02a7217 (uncommitted edits; HEAD now 681a660)
Asked: is "The crowdsec whitelist is tested by replaying access logs, its service and the firewall bouncer have not run" fine, and may two nginx behaviours stay in comments only?

Answered:
- Behaviours: comments only (they explain one setting each).
- Passed tests go to reference/, what never ran stays in the message (same as Q2): "The crowdsec service and its firewall bouncer have not run yet."
- The sentence on the own nginx build is true but already a NOTE; left out.
- New full body of 100 words sent; it supersedes the 02a7217 body from Q2.

### Q7, 2026-12-26, agent 935/PictureStorage: rclone paragraph in 02a7217 (uncommitted edits on 681a660)
Asked: is the new text on host key, cache datasets and offline uploads in style, and does the last sentence belong in the message?

Answered:
- Host key and datasets: comments only, each explains one setting. The ssh-mldsa44-ed25519 reason was gone from the code; advised putting it back at `host_keys`.
- "Immich takes no new uploads while buddy is offline.": in the message, because it limits the whole service.
- New full body of 109 words sent; it supersedes the one from Q6.

### Q8, 2026-12-26, agent 935: final check of the folded history (/var/tmp/enix-fold/repo, development-folded e45303f, base 470baa5)
Asked: check the seven messages against their final diffs, check style, and find other WIP messages the fold made untrue.

New hashes: 0279acb=6d09960, 58a3ea8=cc7750f, b89bca0=52ef50a, 22dddb2=3138aba, 61f3fe7=d4c5cd6, d9edfa3=1149945, 02a7217=3d209f9.

Answered:
- Accepted: 6d09960, cc7750f, d4c5cd6, 1149945, 6d5b4ae.
- 52ef50a: rewrap only (73 columns). 127 words accepted, because the user folds fixes into existing commits.
- 3d209f9: accepted if the firewall bouncer and Tailscale (all but its control server) really ran; not recorded in the repo.
- Replaced: 3138aba (two sentences), bc794d8 (still described pushing TPM-sealed credentials), 5f905ed (reference changed after its last test run).
- Others: only checked for statements on secrets, deploy.nu or signing.

Corrections to earlier answers:
- Q3, 22dddb2: my "What was in its store before stays unsigned" and "no binary cache is configured" were wrong, because cache.nixos.org signs its paths and is configured.

### Q9, 2026-12-26, agent 935: messages update, fetch and immich after user decisions (/var/tmp/enix-fold/msg, worktree on 681a660)
Asked: accepted or replacement text, now that fetch gets its own commit and the video cache of nginx is gone?

Answered:
- update (was 61f3fe7): accepted, if the other mentions of fetch in update.nu (lines 17, 19, 95, 267) also move to the fetch commit.
- fetch (new): last sentence replaced; the hosts must also use the cache, serving it is not enough.
- immich (was 02a7217): "pictures" became "thumbnails and previews"; 108 words. Supersedes the body from Q7.
- Test claims taken from the agent; the reports are not in the repo.

Not seen: the split commits themselves, the scratch clone was removed.

### Q10, 2026-12-27, agent 935 (another session): `restrict` on authorized ssh keys, worktree on 1539656
Asked: where to fold the change, message for a new commit, and the missing WIP prefix on 5da0634.

Answered:
- New commit directly before d32cb07 (Immich): "Restrict authorized ssh keys by default", with a body. A fleet-wide decision gets its own commit (9a0199b). The buddy line folds into d32cb07.
- Open for the user: nous force-enables forwarding but doesn't opt out, so it loses terminal and forwarding. Two message variants sent.
- 5da0634: own commit. Prefix only if the user wrote the subject; shorter option "Make omp on nous wait for the usage reset" (pattern: c0590c3).
- Noted: 5da0634 fails nixfmt --check on nous/default.nix, its parent passes. Rewriting needs a force push.

Checked by evaluation: nous, buddy and gale get `restrict` once per key, devlin has bare keys.

### Q11, 2026-12-27, agent 935: review of the result of Q10 at bb6bcb7
Asked: is the rewritten tip aligned, or should a message or the order change?

Answered: accepted without changes. New hashes: 5192f34 (restrict, new), 57f07c4 (was d32cb07), bd45d71 (was 5da0634, prefix only), bb6bcb7 (was 1539656).
- User decision on exceptions to `restrict`: see the user's decisions, later replaced in Q12.
- Checked: WIP prefix on all commits, worktree identical to bb6bcb7, keys evaluated at 5192f34, 57f07c4 and bb6bcb7. No login or build tested.
- Open: nixfmt on nous/default.nix, force push.

### Q12, 2026-12-27, agent 935: `restrict` per key instead of the general option (worktree against 1539656)
Asked: messages, placement and split after the user rejected the option from Q10 and Q11.

Answered:
- 5192f34: new text, "Restrict authorized ssh keys to what their account needs". Dropped "every" (deploy.nu's temporary installer key is unrestricted) and said that sshd already refused forwarding on most hosts.
- 57f07c4: `from=` needs no sentence, its consequence does: buddy refuses the mount and the backup until gale has a tailnet address. 110 words; supersedes Q9. The TODO in gale/facts.nix needs the same addition.
- bd45d71: shorter subject and nixfmt in the same commit, accepted. bb6bcb7 unchanged.

Correction to Q10 and Q11: "nous stays restricted" no longer holds, see the user's decisions.
Checked by evaluation on seven hosts; no login tested.

### Q13, 2026-12-27, agent 935: no `ssh -R` on devlin and nous, folded into 8d6c519 (was 5192f34; local tip f3528e6)
Asked: is the extended message fine?

Answered: folding is right, message replaced (66 words): `ssh -R` gets its own sentence, "neither" is spelled out. Supersedes the 5192f34 text from Q12.
- Comment corrected: "local" limits who opens the tunnel, not where it ends; `ssh -L` and `-D` still reach other machines.
- Checked by evaluation on devlin, nous and gale; no login tested.

### Q14, 2026-12-27, agent 10252: commit for one comment in modules/secrets/default.nix (new commit on 2ee1d75)
Asked: exact subject, and is a body needed? Draft was "Explain why secrets skip SetCredentialEncrypted".

Answered: "Add note that SetCredentialEncrypted needs the host to encrypt", no body. The subject gives the reason itself; "Add note" is the nix wording for comments (d244f8a, 023deb1), and a reason in the subject may make it longer (0d0a662).
  - Corrected 2027-01-01: "Add note" is one of several wordings for comment-only commits (also 46c30b7, ad59a54, f1a9d60), not the fixed one.
- Depends on the final comment keeping its point (70488 is rewording it). The systemd claim was not checked.

### Note, 2026-12-27: experimental-nix hashes changed again
Agent 935 reports that `development` was force-pushed: tip 28f80ed (was 77e6f86), "Move host secrets into the system generation" is a536084 (was 7a38ccc), no message changed. The experimental-nix hashes in the entries above are from before this; find those commits by subject. The nix hashes are not affected.

### Baseline run, 2027-01-01, requested by Main
Asked: verify and rebuild the baseline, prepare for a review of the development branch.
Done: everything above "Questions answered", plus the corrections marked in the log. No messages judged.
