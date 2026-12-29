# Oracle memory: commit message style of /srv/projects/nix

Snapshot: HEAD e786e27 (2026-09-12), 801 commits, 0 merges, since 2023-12-12.
797 by Bert Proesmans (3 identities), 4 by github-actions[bot].
Before answering: check HEAD still matches; re-verify cited hashes with `git show -s <hash>`.
No written commit rules in the repo; history is the only authority.

## Baseline findings (human commits unless noted)

| Topic | Finding | Evidence |
|---|---|---|
| Format | Plain sentence, no type/scope prefix | 0 conventional commits; `x: y` only from the bot (a228cf1, 18bf97b, 53b1afd, f90f910) |
| Mood | Imperative now; past tense was common until Sept 2024 | -ed openers: 60/142 in 2024H2, 9/134 in 2025H1, 2/155 in 2026H1, 0/22 in 2026H2. Late strays: 0d85c11, f6cae08 |
| Case | Sentence case | 2026: 14/177 lowercase, 11 of them `nix flake update`; others 7ac5cea, 688e5e5, 5c58483 |
| End period | None | 4 of 801: 9167f2c, 2fa78e3, 2486f21, 4f2fd3a |
| Length | Median 33, p90 53, max 102; no enforced limit | 15 over 72, e.g. 9f10369 (102), c92f755 (101) |
| Host/service | Named in plain words, usually at the end: `on buddy`, `for immich` | 731d555, c908edf, 0a11539 |
| Backticks, issue refs, trailers | Absent | 0 backticks, 0 `#N`, 0 `*-by:` trailers |
| Body | Rare: 33/797; 4/177 in 2026 | 9167f2c, 36f7812, 12bd21d, 7e5993e |
| Body shape | 2026: prose explaining why, wrapped <=72. Bullets listing what: old style, last 5709fa2 (2025-02) | as cited |

## Common openers
- Add / Fix (top two, 63 each over all commits), Iterate on, Tweak, Setup, Finish, Disable, Enable, Remove, Cleanup, Move, Increase, Archive.
- `Iterate on X`: another pass on something that exists (39b06e7, 220b830).
- `WIP X`: unfinished, no colon (f0c0631, 600d203). Closed by `Finish X`, or shelved with `Archive ...` (5f300ad, 90fd040).

## Routine commits
- Lock update: `nix flake update` (18) or `Nix flake update` (9). Reason may be appended: 4efce38 `(for haproxy bump)`, f0d6e3a `+ fix warnings`.
- Formatting: latest are 0fca8d6 `Invoke format`, 3d36a0e `Nix fmt`; older `nix fmt`. No settled form.

## Caveats
- Single author, no enforcement: describe tendencies, not rules.
- Weight 2025H2+ over older history when they conflict.
- Do not recommend `dump`, `WIP` alone, `More fixes`, `sigh`: exist, but only in 2024.

## Questions answered
Entry format: date, question, answer, commits cited, corrections to earlier answers.

### Q1, 2026-12-26, agent 935 (session on /srv/projects/experimental-nix, branch development)
Asked: judge six messages 0279acb..d9edfa3 against nix style, rewrite them, say how long is too long, and correct their reference/commit-style-bert-proesmans-nix.md. `WIP: ` stays by user decision.

Answered:
- Body length: longest prose 94 words/11 lines (7e5993e), longest of any kind 112 (8085454, bullets). Aim <=95 words. Theirs ran 56-179.
- Paragraphs: 30/33 human bodies are one; exceptions 9167f2c, c57459b, 66f335b.
- Message = why the commit exists + what the reader must do. Comment = what stays true for whoever edits the line later.
- Bug fixes: `Fix <what goes wrong>` (7e5993e, a357a99). New tool: say its purpose (ab47034).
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
- User decision: devlin is the only exception to `restrict`, nous stays restricted.
- Checked: WIP prefix on all commits, worktree identical to bb6bcb7, keys evaluated at 5192f34, 57f07c4 and bb6bcb7. No login or build tested.
- Open: nixfmt on nous/default.nix, force push.

### Q12, 2026-12-27, agent 935: `restrict` per key instead of the general option (worktree against 1539656)
Asked: messages, placement and split after the user rejected the option from Q10 and Q11.

Answered:
- 5192f34: new text, "Restrict authorized ssh keys to what their account needs". Dropped "every" (deploy.nu's temporary installer key is unrestricted) and said that sshd already refused forwarding on most hosts.
- 57f07c4: `from=` needs no sentence, its consequence does: buddy refuses the mount and the backup until gale has a tailnet address. 110 words; supersedes Q9. The TODO in gale/facts.nix needs the same addition.
- bd45d71: shorter subject and nixfmt in the same commit, accepted. bb6bcb7 unchanged.

Correction to Q10 and Q11: the user wants terminals on all hosts, so "nous stays restricted" no longer holds.
Checked by evaluation on seven hosts; no login tested.

### Q13, 2026-12-27, agent 935: no `ssh -R` on devlin and nous, folded into 8d6c519 (was 5192f34; local tip f3528e6)
Asked: is the extended message fine?

Answered: folding is right, message replaced (66 words): `ssh -R` gets its own sentence, "neither" is spelled out. Supersedes the 5192f34 text from Q12.
- Comment corrected: "local" limits who opens the tunnel, not where it ends; `ssh -L` and `-D` still reach other machines.
- Checked by evaluation on devlin, nous and gale; no login tested.

### Q14, 2026-12-27, agent 10252: commit for one comment in modules/secrets/default.nix (new commit on 2ee1d75)
Asked: exact subject, and is a body needed? Draft was "Explain why secrets skip SetCredentialEncrypted".

Answered: "Add note that SetCredentialEncrypted needs the host to encrypt", no body. The subject gives the reason itself; "Add note" is the nix wording for comments (d244f8a, 023deb1), and a reason in the subject may make it longer (0d0a662).
- Depends on the final comment keeping its point (70488 is rewording it). The systemd claim was not checked.

### Note, 2026-12-27: experimental-nix hashes changed again
Agent 935 reports that `development` was force-pushed: tip 28f80ed (was 77e6f86), "Move host secrets into the system generation" is a536084 (was 7a38ccc), no message changed. The experimental-nix hashes in the entries above are from before this; find those commits by subject. The nix hashes are not affected.
