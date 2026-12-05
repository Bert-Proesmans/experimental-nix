# NixOS deployment tooling: comparison for a non-flake, lon-pinned, GitHub-Actions-driven fleet

Everything below comes from reading project docs, source files and issues on the web. I ran no tools and tested nothing. Claims I could not confirm are marked [UNVERIFIED] or [INFERENCE]. "Today" is 2026-12-05.

## Executive summary

Almost every push tool does the same thing underneath. It builds, runs `nix copy` or `nix-copy-closure` over SSH, runs `nix-env -p /nix/var/nix/profiles/system --set <toplevel>`, then runs `<toplevel>/bin/switch-to-configuration {switch|boot|test}`. They differ in what surrounds that:

- **Real automated recovery is rare.** Only deploy-rs has it on the push side (a "magic rollback" that needs SSH to still work). Morph has a fleet-level health gate but never rolls back. Colmena, clan and `nixos-rebuild` have neither.
- **comin is the pull alternative.** It evaluates and builds on each host, and has no rollback of its own.
- **Boot-counting fallback is now native to NixOS.** `boot.loader.systemd-boot.bootCounting` was merged in June 2026, so it is in unstable (26.11), not in 26.05.
- **Flakes are not required everywhere.**
  - Native non-flake: colmena (`hive.nix`), morph, krops, `nixos-rebuild`, comin (`repositoryType = "nix"`).
  - Flake-first: deploy-rs, clan, lollypops, nixinate, agenix-rekey, ragenix.
- **Secrets are mostly "encrypted in the store, decrypted at activation".** That means sops-nix or agenix, which every tool can sit beside. Colmena, morph, NixOps and lollypops also upload plaintext out-of-band. Only clan generates and rotates secrets for you.

For your fleet the best fit is comin, or colmena driven from the builder host, plus native boot counting. Everything that gates a rollout on health, and the promotion logic, still needs custom code.

## Comparison table

| Tool | Push mechanism | Switch control | Health / rollback | CI story | Secrets | Flakes required? | Maintenance (as of 2026-12-05) |
|---|---|---|---|---|---|---|---|
| nixos-rebuild-ng `--target-host` | local or `--build-host` build, then `nix-copy-closure` (ssh) or `nix copy` | switch/boot/test, `--rollback`, `nix-env --set`, systemd-run | none | script it yourself | none | No (`-f/-A`, NIX_PATH) | in nixpkgs, default since 25.11 |
| colmena | `nix-copy-closure` (default) or `nix copy` over ssh-ng; build local, on target, or via builders | goals build/push/switch/boot/test/dry-activate, `--on`, `-p N`, `--reboot` | none; `--reboot` checks the booted profile | `colmena build/apply` from CI | `deployment.keys`, uploaded to `/run/keys` | No (`hive.nix`) | v0.5.0 (22 Sep, 2026 inferred); commits daily |
| deploy-rs | `nix copy` over ssh with `--substitute-on-destination`; optional `remoteBuild`; optional signing | switch/boot/test, `profilesOrder`, `--groups`, multi-target abort | magic rollback (SSH confirm + timeout) | `deployChecks` for `nix flake check` | none | flake-first; `--file` is "experimental" | v1.0.0 2026-10-19; commit 2026-12-04; 40 PRs and 95 issues open |
| morph | `nix-copy-closure`, local build | switch/boot/test/dry-activate, `--limit/--skip/--every`, tag ordering | command and HTTP health checks gate the next host; no rollback | `morph build/deploy` | `secrets` via scp, outside the store | No (`.nix` deployment) | last commit 2026-07-20 (mostly dependabot) |
| comin | pull: evaluates and builds on the host; substitutes from caches | `main` uses switch/boot, `testing-<host>` uses `test`; profile in `system-profiles/comin` | none (issue #59 open); post-deploy hook | CI only pushes a git commit | none; use sops-nix/agenix | No (`repositoryType="nix"`) | v0.14.0 (19 Jul, 2026 inferred); active |
| clan (clan-core) | local, build-host or target build; `nix copy --no-check-sigs` over ssh-ng | `--set`, then `boot`, then `switch` via systemd-run | none; one retry; inhibitor detection | flake-based | `vars` (sops, age, pass, custom) | Yes | main commit 2026-11-23; docs 25.11 and 26.05 |
| NixOps (classic) | `nix-copy-closure` [INFERENCE] | not investigated | none found | n/a | `deployment.keys` to `/run/keys` | No [UNVERIFIED] | "low-maintenance mode, not suited for new projects" |
| NixOps4 + nixops4-nixos | not verified | `bin/apply`: `nix-env --set` + systemd-run `switch-to-configuration` | none | n/a | resource model (OpenTofu-style state) | flake or `nixops4.nix` via `--file` | "in development"; no releases; nixops4-nixos "pre-release" |
| krops | rsync of sources to `/var/src`; build on target or `buildTarget` | `nixos-rebuild <operation> -I /var/src` | none | `nix-build krops.nix` | `pass` / `passage` sources | No | v2.0.0 tag, commits within days (cgit) |
| lollypops | flake copy (rsync-like), then `nixos-rebuild` on target | `REBUILD_ACTION` env | none | `nix run .#lollypops` | local `cmd` output placed in `/var/src/lollypops-secrets` | Yes | last commit 2026-10-11 |
| bento | pull via SFTP chroot, then `nixos-rebuild` | default | none | `bento` script | "soon" | No (auto-detects) | last commit 2024-12-29 |

## Per-tool subsections

### nixos-rebuild-ng (baseline)

- **Push.** `copy_closure` uses `nix-copy-closure --to/--from` for the ssh store type and `nix copy` otherwise. A `--build-host` builds remotely and copies host-to-host. [nix.py](https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/by-name/ni/nixos-rebuild-ng/src/nixos_rebuild/nix.py)
- **Switch.** It sets the profile with `nix-env`, runs `switch-to-configuration` via `systemd-run` (with a fallback if systemd is not usable), and supports `--rollback` through `nix-env --rollback -p`. [services.py](https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/by-name/ni/nixos-rebuild-ng/src/nixos_rebuild/services.py)
- **Re-exec.** It re-executes itself using the nixos-rebuild built from the target configuration.
- **Health / rollback.** None.
- **Non-flake.** `-f/-A` (`BuildAttr`) is supported.
- **CI.** SSH key as a secret, plus your own script.
- **Secrets.** None.
- **Serokell's view.** The 2026 post says it "may be all you need" for a single host. [blog](https://serokell.io/blog/deploy-rs-nix)

### colmena

- **Push.**
  - Default: `nix-copy-closure` with optional `--use-substitutes` and `--gzip`.
  - Opt-in: `nix copy --no-check-sigs --substitute-on-destination` over `ssh-ng://`. [ssh.rs](https://raw.githubusercontent.com/nix-community/colmena/main/src/nix/host/ssh.rs)
  - Builds happen locally, on the target (`--build-on-target`), or via `meta.machinesFile`. [CLI](https://colmena.cli.rs/unstable/reference/cli.html)
- **Switch.**
  - `activate` sets the profile only for goals that should switch it, then runs `switch-to-configuration <goal>`.
  - `--on host,@tag,glob`; `-p N` parallelism (default 10), so `-p 1` is serial.
  - `--reboot` waits for a changed boot_id and errors if the new profile is not the active one.
- **Health / rollback.** None. Whether remaining nodes continue after a failure is [UNVERIFIED].
- **CI.** Run `colmena build` or `apply`, with `--keep-result` for GC roots. A public cache hosts colmena itself. [README](https://raw.githubusercontent.com/zhaofengli/colmena/main/README.md)
- **Secrets.** [keys docs](https://colmena.cli.rs/unstable/features/keys.html)
  - `deployment.keys` takes `text`, `keyFile` or `keyCommand`, uploaded to `/run/keys` (tmpfs, lost on reboot).
  - `uploadAt` is pre- or post-activation. Each key gets a `<name>-key.service` unit.
  - Flakes copy the whole repo into the world-readable store, so use a quoted absolute path for `keyFile`.
- **Flakes.** Not required: `hive.nix` with `meta.nixpkgs = import <pinned>`. Flake use needs a `colmenaHive` output, and legacy flake evaluation was dropped in Nov 2026. [commits](https://github.com/nix-community/colmena/commits/main)
- **Status.** [releases](https://github.com/nix-community/colmena/releases) show v0.5.0 on "22 Sep"; the year is not in the page text.

### deploy-rs

- **Push.**
  - `nix copy --to ssh://user@host`, with `--substitute-on-destination` unless `fastConnection`. `--no-check-sigs` is added unless `check_sigs` is set.
  - `LOCAL_KEY` triggers `nix sign-paths -r -k`.
  - `remoteBuild` builds on the target instead.
  - [push.rs](https://raw.githubusercontent.com/serokell/deploy-rs/master/src/push.rs), [README](https://raw.githubusercontent.com/serokell/deploy-rs/master/README.md)
- **Switch.**
  - The NixOS activator runs `$PROFILE/bin/switch-to-configuration switch`, then `sed -i '/^default /d' loader.conf` for systemd-boot.
  - `boot`, `test` and `dryActivate` variants exist. `profilesOrder` orders profiles within a node.
  - `--targets` fails the whole run and rolls back the nodes that succeeded.
  - Activation is sequential across nodes. [flake.nix](https://raw.githubusercontent.com/serokell/deploy-rs/master/flake.nix), [blog](https://serokell.io/blog/deploy-rs-nix)
- **Rollback.**
  - After activation the client reconnects and confirms. No confirmation within `confirmTimeout` (default 30 s) triggers a rollback.
  - The rollback runs `nix-env --rollback`, deletes the failed generation, and re-runs the old `deploy-rs-activate`.
  - The signal is `magic_rollback && !boot && !dry_activate`, so `--boot` gets no rollback.
  - Lost SSH therefore means automatic rollback, but this is not boot-entry based. [activate.rs](https://raw.githubusercontent.com/serokell/deploy-rs/master/src/bin/activate.rs)
  - It does not run its own unit-failure probe in the code I read. Any "failed unit" rollback would come from `switch-to-configuration` exiting non-zero [INFERENCE].
- **Non-flake.** `--file` is "experimental", and the README says to use flake-compat. [cli.rs](https://raw.githubusercontent.com/serokell/deploy-rs/master/src/cli.rs)
- **CI.** `deployChecks` plugs into `nix flake check`. Serokell's own CI deploys app profiles.
- **Secrets.** None.

### morph

- **Push.** `nix-copy-closure` (`--use-substitutes` if `substituteOnDestination`); the build is local. [nix.go](https://raw.githubusercontent.com/DBCDK/morph/master/nix/nix.go)
- **Switch.**
  - `nix-env --profile … --set` then `bin/switch-to-configuration <action>` for switch or boot. [ssh.go](https://raw.githubusercontent.com/DBCDK/morph/master/ssh/ssh.go)
  - Hosts run strictly serially, in a loop of push, secrets, pre-checks, activate, optional reboot, post-secrets, health checks.
  - A failed health check exits with "Not deploying to additional hosts". [morph.go](https://raw.githubusercontent.com/DBCDK/morph/master/morph.go)
  - `--limit/--skip/--every` and `network.ordering.tags` give canary/wave ordering.
- **Health.** Command checks (run on the host) and HTTP checks (run from the deployer), repeated until success. There is no rollback. [README](https://raw.githubusercontent.com/DBCDK/morph/master/README.md)
- **Secrets.** `secrets` are copied via scp, never in the store, with pre- and post-activation phases.
- **Flakes.** Not needed: it takes a plain `.nix` deployment file.
- **Status.** Low activity; the README mentions a possible "complete rewrite". [commits](https://github.com/DBCDK/morph/commits/master)

### comin

- **Pull.**
  - Host-side agent polling git remotes (60 s default).
  - Builds on the host: `nix-instantiate`/`nix-store -r` for non-flake, `nix derivation show`/`nix build` for flake. [utils.go](https://raw.githubusercontent.com/nlewo/comin/main/internal/executor/utils.go)
  - "No local evaluation mode with Niks3/Cachix pinning" is an unchecked TODO. [features](https://raw.githubusercontent.com/nlewo/comin/main/docs/features.md)
  - Substitution from caches [INFERENCE]. If the closure is in a cache, the host should still evaluate it, then fetch it.
- **Switch.** [howtos](https://raw.githubusercontent.com/nlewo/comin/main/docs/howtos.md)
  - `nix-env --set` into `/nix/var/nix/profiles/system-profiles/comin`, then `switch-to-configuration <op>`. Retention policies prune old profiles.
  - `testing-<hostname>` branches (must sit on top of `main`) run `test`, so no boot entry is written. A reboot rolls back.
  - Reboot detection, suspend/resume and switch inhibitors exist.
- **Health / rollback.** None. Maintainer: "comin doesn't have anything to detect a failure after a deployment". Issue [#59](https://github.com/nlewo/comin/issues/59) is still open. `postDeploymentCommand` is a hook only.
- **Security.** Optional GPG or SSH commit-signature checks; it refuses force-pushed `main`.
- **Non-flake.** `repositoryType = "nix"` plus `systemAttr`, since v0.10.0.
- **Secrets.** None integrated; the host needs git credentials.
- **Status.** [releases](https://github.com/nlewo/comin/releases): v0.14.0 on "19 Jul". The release-notes file prints 2025-07-19, but surrounding dated entries are 2026.

### clan (clan-core)

- **Push.**
  - Evaluation is local. The build runs on the target by default, on `deploy.buildHost`, or locally with `--build-host localhost`.
  - Flake sources go to a remote builder via `nix copy --no-check-sigs` (or `nix flake archive`). The build host then runs `nix copy --to ssh-ng --no-check-sigs` to the target. [update.py](https://git.clan.lol/clan/clan-core/raw/branch/main/pkgs/clan-cli/clan_lib/machines/update.py), [build-host](https://clan.lol/docs/26.05/guides/build-host)
- **Switch.** `nix-env --set`, then `switch-to-configuration boot`, then `switch`, both under `systemd-run --pipe --wait` so SSH drops do not kill activation.
  - It retries once, then checks `readlink /run/current-system`.
  - Switch inhibitors are reported with a "reboot" hint; `--no-check` skips them.
  - Machines update concurrently through an async runtime; the concurrency cap is [UNVERIFIED].
- **Health / rollback.** None; the `boot` step is the only safety net.
- **Secrets.**
  - Vars are generators with prompts, dependencies, `--regenerate` and `neededFor` (partitioning/activation/users/services). Backends are sops (default), password-store, age and custom. [concepts](https://clan.lol/docs/26.05/guides/vars/vars-concepts)
  - With sops, secrets are decrypted on the host into `/run/secrets` and are encrypted in the repo. Machine age keys are auto-generated. [secrets doc](https://clan.lol/docs/26.05/guides/vars/sops/secrets)
  - After revoking access, rotate the underlying secret.
- **Flakes.** Required; the docs say to enable `experimental-features = nix-command flakes`. [guide](https://clan.lol/docs/25.11/getting-started/creating-your-first-clan)
- **Status.** [repo](https://git.clan.lol/clan/clan-core) shows a main commit on 2026-11-23.

### NixOps and NixOps4

- **NixOps (classic).** The README warns "low-maintenance mode and probably not suited for new projects". [repo](https://github.com/NixOS/nixops)
  - Keys: `deployment.keys` (`text`/`keyCommand`/`keyFile`) land in `/run/keys` with a `<name>-key.service` unit. [keys.nix](https://raw.githubusercontent.com/NixOS/nixops/master/nix/keys.nix)
  - It carries a state file.
- **NixOps4.** The README says "Status: in development" and the repo has no releases; commits are active (last 2026-12-02, mostly lock updates). [README](https://raw.githubusercontent.com/nixops4/nixops4/main/README.md), [commits](https://github.com/nixops4/nixops4/commits/main)
  - NixOS deployment lives in a separate pre-release repo. Its `bin/apply` does `nix-env --set` and `systemd-run … switch-to-configuration`. [apply.sh](https://raw.githubusercontent.com/nixops4/nixops4-nixos/main/modules/nixos/apply/apply.sh)
  - A `nixops4.nix` non-flake entry (`--file`) was added in July 2026. [commit](https://github.com/nixops4/nixops4/commits/main)
  - The upstream `apply.sh` comment says rollback is the caller's job.
  - The closure-copy mechanism is [UNVERIFIED].

### krops

- **Push.** It rsyncs sources (nixpkgs, config, secrets) to `/var/src` on the target. The build runs on the target, or on a `buildTarget` that then copies to the target. [about](https://cgit.krebsco.de/krops/about/)
- **Switch.** It runs `nixos-rebuild <operation> -I /var/src`; the default operation is switch.
- **Health / rollback.** None.
- **Secrets.** `pass` and `passage` sources, outside the store.
- **Flakes.** Not needed; `nix-build krops.nix` is the entry. Flake support is optional.
- **Status.** [log](https://cgit.krebsco.de/krops/log/) shows v2.0.0 and commits within days.

### lollypops, nixinate, bento

- **lollypops.** A go-task wrapper that copies the flake and runs `nixos-rebuild` on the target. [README](https://github.com/pinpox/lollypops)
  - `REBUILD_ACTION` selects boot/test/dry-activate.
  - Secrets come from a local `cmd` (pass, bitwarden…) and are written to `/var/src/lollypops-secrets` at mode 0400.
  - Flake required; last commit 2026-10-11. [commits](https://github.com/pinpox/lollypops/commits/main)
- **nixinate.** Flake `apps` that run `nix copy` then SSH activation; `buildOn` is local or remote. The README calls it a "proof of concept". [README](https://github.com/MatthewCroughan/nixinate) Activity is [UNVERIFIED]; the commits page would not load.
- **bento.** A pull model over an SFTP chroot using systemd timers and `nixos-rebuild`; it auto-detects flakes. [README](https://github.com/rapenne-s/bento) Last commit 2024-12-29 [commits](https://github.com/rapenne-s/bento/commits/main), so effectively dormant.

## Secrets integrations (criterion 5)

- **sops-nix.** [README](https://raw.githubusercontent.com/Mic92/sops-nix/master/README.md)
  - Encrypted files go in the store; they are decrypted at activation into `/run/secrets` (symlink to `/run/secrets.d/N`, tmpfs/ramfs). Users' secrets go to `/run/secrets-for-users`.
  - Age keys derive from SSH host keys via `ssh-to-age`.
  - It has a niv/`fetchTarball` install path.
- **agenix.** [README](https://raw.githubusercontent.com/ryantm/agenix/main/README.md), [reference](https://ryantm.github.io/agenix/reference/)
  - Decrypts to `/run/agenix/<name>` at activation.
  - It has niv/fetchTarball/channel installs. [threat model](https://ryantm.github.io/agenix/threat-model-warnings/): no MAC on `age`, so write access to the file allows modification; not post-quantum safe; rotate if exposed.
- **agenix-rekey.** "flakes-only project", adds rekeying and generators on top of agenix. [README](https://raw.githubusercontent.com/oddlama/agenix-rekey/main/README.md)
- **ragenix.** "only strives for supporting Nix Flakes". [README](https://github.com/yaxitech/ragenix)
- **Store world-readability.** Colmena's docs state that flakes copy the repo "into the Nix store", making it world-readable. The same applies to any plaintext in the store, whatever tool deploys it. [colmena keys](https://colmena.cli.rs/unstable/features/keys.html)
- **Threat model.** Encrypted-in-store is safe only while the host key stays secret and secrets are rotatable. Out-of-band upload (colmena, morph, NixOps, lollypops) keeps plaintext off disk persistence. It does need a deployer holding the plaintext and a re-upload after each reboot.

## Cross-cutting patterns

- **Magic rollback (deploy-rs).**
  - It depends on live SSH, roll back by running the old activation, and is not boot-persistent.
  - `--boot` disables it, and deploy-rs deletes loader.conf's `default` line after switching.
- **Boot counting (native NixOS).**
  - `bootCounting` (systemd-boot only) writes new entries with a counter; `systemd-bless-boot.service` clears it once `boot-complete.target` is reached.
  - Bad entries are skipped in favour of an older generation. [module](https://raw.githubusercontent.com/NixOS/nixpkgs/master/nixos/modules/system/boot/loader/systemd-boot/systemd-boot.nix)
  - Boot entries are now content-hashed (`nixos-<hash>.conf`), and tests moved from `bootctl set-default` to `switch-to-generation`. [PR #447173](https://github.com/NixOS/nixpkgs/pull/447173)
  - It covers kernel-level failures that no deploy tool can.
- **Pull with test-then-promote (comin).**
  - The `testing-<host>` branch with `test` leaves the boot entry unchanged, so the manual rollback is a reboot. No tool automates it.
  - Maintainer position: pushing commits and rebooting are the only inputs. [#59](https://github.com/nlewo/comin/issues/59)
- **Health gate between hosts.** Only morph has it.
- **Push vs pull.**

| | Push | Pull |
|---|---|---|
| Control | immediate, ordered, canaries | host-driven, eventually consistent |
| Rollback | needs the deployer to still reach the host | local agent can act without connectivity |
| Credentials | deployer holds SSH to every host | hosts hold git read access |
| Eval and build | once, at the builder or CI | per host (comin) |
| Offline hosts | miss the rollout | catch up on next poll |

## Fit for a non-flake, lon-pinned, GitHub-Actions-driven, small fleet with an hourly builder host

### Ranked recommendation

1. **comin plus native boot counting.**
   - **Why.** It runs non-flake repos (`repositoryType = "nix"`), the `next` branch maps to a git remote, and it works for hosts that are offline or sleep. `testing-<host>` plus `test` is a built-in canary. Commit-signature checks cover the CI-to-host trust path. [howtos](https://raw.githubusercontent.com/nlewo/comin/main/docs/howtos.md)
   - **Caveats.**
     - Hosts evaluate and build themselves. Push builder outputs to a cache so they only substitute.
     - bootCounting needs unstable/26.11 and systemd-boot.
     - Git credentials live on every host.
     - lon sources are fetched on the host with no pinning guard [INFERENCE].
2. **colmena run from the builder host (or an Actions job that can reach the fleet).**
   - **Why.** Native `hive.nix`, `--on @tag`, `-p 1` for serial, goals `boot`/`test`, and `--reboot` verifies the booted profile. `deployment.keys` handles secrets that must not be in the store. The builder already has the closures, so `push` is cheap. [CLI](https://colmena.cli.rs/unstable/reference/cli.html)
   - **Caveat.** It has no health gate and no rollback.
3. **morph.**
   - **Why.** Native non-flake, with the only built-in health gate and serial/limit controls, the closest match to your removed controller.
   - **Caveat.** Slower maintenance; no rollback.
4. **nixos-rebuild-ng with a thin script.** The floor: `--target-host` works with `-f`. You write everything else.
5. **deploy-rs.**
   - **Why.** The best automated push-side recovery.
   - **Caveat.** Flake-first. `--file` is "experimental" and its docs steer to flake-compat, which fights a lon workflow.
6. **clan.** Flake-only and a whole-fleet framework; not worth it for this fleet. Its `vars` generators are the only built-in secret generation and rotation.
7. **NixOps, NixOps4, krops, lollypops, nixinate, bento.** No clear advantage over the above for this fleet. NixOps4 has no releases.

### Coverage of your earlier custom pipeline

| Old piece | Covered by | Not covered |
|---|---|---|
| Staged boot entries with fallback | boot counting for fallback (unstable/26.11, systemd-boot); comin `testing` + `test` for stage-without-boot-entry; colmena/deploy-rs `boot`/`test` goals | any tool that drives `bootctl set-default` or one-shot entries [UNVERIFIED negative] |
| Health gate | morph (between hosts, no rollback); deploy-rs (SSH reachability only) | comin, colmena, clan: none |
| Controller (waves, canaries, promote) | morph `--limit/--every` + tag ordering; colmena `--on`/`-p`; comin per-host testing branch | automatic "promote after N healthy hosts"; cross-host abort-and-rollback outside deploy-rs |

### Custom code you would still write

- Pushing builder outputs to a cache (attic/harmonia/cachix are generic options I did not verify here) so comin hosts only substitute.
- A health probe and promote step. With comin, `postDeploymentCommand` is the only hook, so rollback after failure is yours.
- Orchestration across hosts if you use colmena (batching, stop-on-failure, reboot windows).
- Secrets bootstrap: host age keys from SSH host keys for sops-nix or agenix, and a rotation procedure.
- Alerting when a host sticks on an old generation.

## Could not verify

- nixinate's last commit (the commits page did not load).
- Whether divnix/hive is maintained; I only saw it described as a Colmena/std wrapper. pushnix and terraform-nixos were not assessed.
- Release years for colmena v0.5.0 ("22 Sep") and comin v0.14.0 ("19 Jul"). I inferred 2026 from surrounding dates.
- Whether NixOS 26.05 lacks `bootCounting`. I inferred it from the 26.05 branch and the PR timeline (merged June 2026).
- Whether deploy-rs does its own failed-unit check (I found none in the code).
- Whether the deploy-rs `--file` flake-less mode is reliable beyond the "experimental" warning.
- Whether `comin rollback` or any health check was ever implemented. Only proposals appear in issue #59.
- Whether colmena stops or continues other nodes after a node fails.
- NixOps4's closure-copy mechanism and clan's exact concurrency cap.
- What clan uploads to the host for the sops backend (encrypted files vs the machine key at `/var/lib/sops-nix`); only the directory comment was visible.
- Attic/harmonia/cachix integration details; I mention them generically.