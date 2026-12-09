# Commit writing style: Bert-Proesmans/nix

Source: https://github.com/Bert-Proesmans/nix (801 commits, single author, NixOS homelab flake). Sampled subjects plus all multi-line bodies (~200 body lines).

## Summary
Terse, task-log commits. Subject says *what changed on which host/service*; body (rare) says *why*, written as a short technical diagnosis. Tone is calm, pragmatic, dry. Emotion shows up only in occasional low-key asides, not in routine commits.

## Subject line
- Imperative, sentence case, no trailing period (about 45% start with Fix/Add/Update/Remove/Disable/Enable/Tweak/Iterate/Improve). Early history (2024-ish) used past tense: "Added boot test", "Renamed inputs". Later history is imperative.
- No Conventional Commits prefixes (0 of 801 use `feat:` / `fix:`). No emoji, no ticket IDs.
- Short: median 33 chars, max ~100. Longer only when the reason is packed into the subject ("Disable systemd-ssg-generator on virtual machine profile because it spams the journal on oracle cloud").
- Names the target: host (`buddy`, `freddy`, `development host`), service (`immich`, `varnish`, `haproxy`, `kanidm`, `crowdsec`), or tool.
- Use `Fix <thing>` for a bug, `Add/Remove/Disable/Enable <thing>` for config toggles, `Upgrade/Downgrade <pkg> to vX` for versions.
- Recurring verbs for incremental work: `Iterate on <thing>`, `Tweak <thing>`, `Another iteration on …`, `More iteration on …`, `<thing> again`, `WIP <thing>`, `Archive <thing>` (parking dead code), `Cleanup …`.
- Routine housekeeping is bare: `nix flake update`, `Nix fmt`, `Invoke format`, `flake.lock: Update` (the latter has the auto-generated body).
- Parenthetical qualifiers for context: `Nix flake update (for haproxy bump)`, `Migrate git signing options (home-manager)`, `Disable immich password login (again)`, `Disable KVM on development host (broken)`.

## Body (used on roughly 1 in 10 non-trivial commits)
- Only when the *why* is non-obvious: a bug cause, a protocol quirk, a design tradeoff, an abandoned approach.
- Structure: problem/cause first, then what was done, then the consequence. 2-8 plain lines, wrapped around 70-72 cols, no bullets, no headers.
- Impersonal technical prose, present tense for facts ("Upstreams expect SNI in check TLS handshake but …"), past/perfect for the action ("the TLS checking has been disabled").
- Honest about dead ends and unknowns: "Didn't dug in to find out why stage-1-boot isn't happy with that setup", "gonna need some more standalone experimentation".
- Credits external sources plainly: "Code changes courtesy of Aikido".
- Example shape:
  ```
  Disable health check with TLS

  Upstreams expect SNI in check TLS handshake but the loadbalancers cannot
  be configured with an SNI without certificate verification.
  Since the given certificate could be anything, and because loadbalancer
  check is not the right place to fully verify server, the TLS checking
  has been disabled.
  ```

## Emotion / voice
- Default: neutral, matter-of-fact, workmanlike. Persistence is expressed through repetition ("Iterate on varnish caching config" x5, "again", "once more"), which reads as patient grind rather than frustration.
- Mild resignation and wry humour, rarely: "(sadly)", "I read the oauth and openid specifications.. cannot redirect …", "Went through the whole home-manager shebang --'", "Have to enable the options, derp", "Finish expedition to zram", "Vault has broken IPV6 link-local address parsing..".
- Rare outbursts, mostly early on: "Nginx on VSOCKS HUZZAAAH!", "Moar fixup!", "Changed lotta stuff", "Effed up trigger branch name filter", one profanity about a vendor bug ("Workaround HyperV DNS fuckup"). Roughly 1-2% of commits. Later history is more restrained.
- Uses trailing `..` or `--'` for sighs; no exclamation marks in routine work; lowercase informal subjects (`enable buddy wake-on-lan`, `tweak immich caching rules`) appear occasionally.
- Blame goes to systems/vendors/protocols, never to people. Self-deprecation is light ("derp", "Effed up").
- Dry candour about WIP: commits are honestly labelled `WIP`, `Archive WIP for …`, `Move WIP forgejo`.

## How to imitate
1. One-line imperative subject naming the component and the change; ≤ ~60 chars.
2. Add a body only for non-obvious why; cause, action, consequence, plain sentences.
3. Prefer `Iterate on` / `Tweak` / `again` over pretending a series of attempts was one clean change.
4. Keep affect understated: a single wry aside or "(sadly)" is the ceiling; no emoji, no exclamation marks except a rare genuine win.
5. Name hosts/services explicitly; admit uncertainty and dead ends directly.
6. Housekeeping commits stay bare (`nix flake update`).
