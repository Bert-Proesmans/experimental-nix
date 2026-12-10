# Kernel and userspace OOM killers: reference and NixOS proposal

- Scope: how Linux decides who dies when memory runs out, what the userspace killers add, what systemd and the distributions recommend, and what to configure on each host of this repo. Companion of `reference/zswap-vs-zram.md` (swap layout; this doc starts where that one ends: "zram needs a userspace OOM manager", section 1 and 4b there).
- Versions this repo evaluates to (checked with `nix eval`, 2026-12-10): kernel 6.18.66, systemd 262.2, Nix 2.35.6, nixpkgs pin `/nix/store/g1gky855q4lja7acc3palc1ajhhw24rh-source` (NixOS 26.11), ZFS 2.4.5 on beta. systemd man pages quoted here are the 262.2 pages from the store (online: <https://www.freedesktop.org/software/systemd/man/latest/>).
- Items marked **[INFERENCE]** were not read in a source or measured; they are deductions and must be verified. Everything else cites a URL or a repo/pin path.
- The proposed Nix code in section 9 was evaluated (not booted) on bootstrap, builder, devlin, nous, toot, gale and beta by injecting it with `system.extendModules`; the generated unit files were inspected. Nothing was run under memory pressure.
- Applied 2026-12-10 (built, not booted, on every host; gale evaluated only): the shared module lives at `modules/personality/oom.nix` (imported by `common.nix`, next to the other unconditional host config) instead of `modules/oom.nix`; `modules/oomd.nix` is deleted; the host overrides of section 9 are in place except the nous `agents.slice` + `agent-run` wrapper, which needs a runtime test and a change in how agents are started. Section 2 describes the state before.

## 1. Summary

1. Every host already runs `systemd-oomd` (nixpkgs enables it by default) but, except nous, it monitors nothing: `enableRootSlice`/`enableSystemSlice`/`enableUserSlices` are false (verified by eval on all eight hosts). `modules/oomd.nix` is archived and imported only by nous. So today bootstrap, toot, poot, gale (zram only) and beta (no swap at all) have only the kernel OOM killer, which is the worst combination for zram (section 3.3).
2. Recommended model: **systemd-oomd on `system.slice` and `user.slice` (pressure rule, 80 % / 20 s, nixpkgs default limit + the repo's Fedora duration), plus the swap rule on `-.slice` as backstop; protect sshd/journald/logind/networkd/resolved with `ManagedOOMPreference=omit` + low `OOMScoreAdjust` + `MemoryLow` (and a `MemoryLow` on `system.slice`, otherwise it does nothing); make nix-daemon the preferred victim** (`OOMScoreAdjust=250`, `MemoryHigh`/`MemoryMax`, `OOMPolicy=continue`). The kernel OOM killer stays the last resort; no `panic_on_oom`.
3. Shipping it as one shared module `modules/oom.nix` (added to `modules/default.nix`, replacing `modules/oomd.nix`) plus small per-host overrides (section 9).
4. Facts found while reading that change the old module's meaning (section 9.3): `DefaultMemoryPressureLimit = "60%"` in `oomd.nix` is dead for the three slices (nixpkgs sets 80 % on the slice units), `psi=1` is redundant (`CONFIG_PSI_DEFAULT_DISABLED` is unset), the `Default*Accounting` block is redundant, and the `MemoryLow` on sshd/logind is ineffective without a `MemoryLow` on the parent slice.
5. `sshd` must **not** get `OOMScoreAdjust` (OpenSSH already protects its listener and hands the original value to every session; a value here would also protect every login shell and everything started from it).
6. `builder` and `nous` have `RuntimeWatchdogSec=30s` (softdog) from `modules/health`: a thrash that starves PID 1 for 30 s reboots the host. oomd needs about 20-30 s to act (section 4.1), so the two compete; on nous a reboot loses the whole tmpfs root.

## 2. Current state in the repo (verified)

`nix eval` of `<host>.nix` `system.config`:

| Host | oomd enabled | monitored slices | oomd settings | swap | notable kernel params / sysctl | Notes |
|---|---|---|---|---|---|---|
| bootstrap (ISO, x86_64 + aarch64) | yes (default) | none | none | zram 50 % | `zswap.enabled=0`, `nohibernate`, `vm.page-cluster=0`, `vm.overcommit_memory=1` | overcommit=1 comes from `profiles/installation-device.nix` in the pin |
| builder | yes | none | none | zswap + `/dev/disk/by-partlabel/disk-main-swap` (4 GiB) | `panic=10`, `boot.panic_on_fail`, zswap params | `proesmans.health` sets `RuntimeWatchdogSec=30s`, `RebootWatchdogSec=10min`; `softdog` loaded |
| devlin | yes | none | none | zswap + 4 GiB partition | zswap params | no health module, no watchdog |
| nous | yes | root + system + user | `DefaultMemoryPressureDurationSec=20s`, `DefaultMemoryPressureLimit=60%` | zram 50 % | `psi=1`, `zswap.enabled=0`, `panic=10`, `boot.panic_on_fail` | tmpfs root (`size=50%`), `/tmp` tmpfs 25 %, `/dev/shm` 25 %; health module (watchdog 30 s) |
| toot, poot | yes | none | none | zram 50 % (`oci.nix`) | none | 1 GiB, LUKS; a reboot needs the tang unlock |
| gale | yes | none | none | zram 50 % (`oci.nix`) | none | `nixpkgs.hostPlatform = aarch64-linux`; **RAM is not stated anywhere in the repo** (`oci.nix` only says the Always Free A1 shape exists). **[INFERENCE]** Oracle's Always Free A1 allowance is up to 4 OCPU / 24 GB total across instances, so gale is somewhere between 1 and 24 GiB |
| beta | yes | none | none | **none** (no swap, no zram) | `nohibernate` | bare metal (ahci/nvme modules), LUKS root + `/nix`, native-encrypted ZFS data pool; RAM unknown |

Not in the pin's NixOS modules for this repo: `services.earlyoom` and `services.nohang` exist in the pin (`nixos/modules/services/system/earlyoom.nix`, `nohang.nix`) but are enabled nowhere.

Observed on the workstation this doc was written on (hostname `llm-host`, 16 GiB, 10 vCPU, `Swap: 0`, with `home-bert\x2dproesmans-.config.mount` and `code-server.service`, i.e. nous-like; its `Swap: 0` means it predates the zram change **[INFERENCE]**): oomd active, `/etc/systemd/oomd.conf` = 20 s / 60 %, `system.slice` and `user.slice` carry `ManagedOOMMemoryPressure=kill` with `ManagedOOMMemoryPressureLimit=3435973836` (= 80 % of 2^32-1, so the slice value, not the 60 % of `oomd.conf`, applies), cgroup2 mounted with `nsdelegate,memory_recursiveprot`, `system.slice/memory.low = 0`, `system-oomd.service` `memory.min = memory.low = 64M`, `vm.panic_on_oom=0`, `vm.oom_kill_allocating_task=0`, `vm.oom_dump_tasks=1`, `vm.overcommit_memory=0`, `kernel.sysrq=16`, `lru_gen/min_ttl_ms=1000` (not the kernel default 0, so someone set it there), PSI memory all zero.

## 3. The kernel OOM killer

### 3.1 When it runs and whom it picks

- It runs when an allocation cannot be satisfied after reclaim and compaction made no progress (global), or when a cgroup hits `memory.max` and cannot reduce usage (cgroup-scoped). <https://docs.kernel.org/admin-guide/cgroup-v2.html> (`memory.max`: "the OOM killer is invoked in the cgroup"; `memory.high`: "never invokes the OOM killer").
- Selection (`mm/oom_kill.c`, `oom_badness()`, v6.18.66, <https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/mm/oom_kill.c?h=v6.18.66>): `points = rss (anon + file + shmem pages mapped by the task) + swap entries + page-table pages`, then `points += oom_score_adj * totalpages / 1000`. `oom_score_adj = -1000` (OOM_SCORE_ADJ_MIN) makes the task unkillable; tasks with `MMF_OOM_SKIP` or in vfork are skipped. The kernel scans all tasks (or only those of the memcg for a cgroup OOM) and kills the highest score. `/proc/<pid>/oom_score` shows the result, effective range [0, 2000] because the adjustment is included. <https://docs.kernel.org/filesystems/proc.html> (section 3.1/3.2).
- Consequences:
  - It judges **processes, not services**, and knows nothing of importance: a leaking 40 MiB daemon is not a candidate, sshd with 8 MiB is not either, but a login shell with a 3 GiB child tree loses the child, not necessarily the right one.
  - Swapped-out pages count (`MM_SWAPENTS`), so compressed-swap hosts do not hide a hog from it.
  - **tmpfs content (shmem) not mapped by any task is nobody's `rss`**, so killing processes does not free it and it never causes a kill by itself. **[INFERENCE from the formula above]** This matters for nous (tmpfs root + `/tmp` + `/dev/shm`): memory held by files is the one consumer no OOM killer can reclaim; only swap-out (zram) and the size caps help. The cgroup doc lists `shmem` among the memcg stats ("tmpfs, shm segments, shared anonymous mmap()s"), so it is charged to the writer's cgroup; what happens to that charge when the cgroup is removed (reparenting to the parent) is **[INFERENCE]**.
- `memory.oom.group` (cgroup v2): "the cgroup should be treated as an indivisible workload by the OOM killer ... all tasks belonging to the cgroup or to its descendants are killed together or not at all"; tasks with `oom_score_adj = -1000` are exempt; an OOM inside a cgroup never kills outside it. systemd sets it from `OOMPolicy=kill`. <https://docs.kernel.org/admin-guide/cgroup-v2.html>
- Knobs (<https://docs.kernel.org/admin-guide/sysctl/vm.html>, defaults observed on the workstation):
  - `vm.panic_on_oom` (0): 1 panics on a system-wide OOM only, 2 also on cgroup OOMs. The source skips the panic for sysrq-triggered OOMs and, for value 1, for cpuset/mempolicy/memcg constraints (`check_panic_on_oom()`). Not recommended anywhere here: builder and nous would reboot through `panic=10` (nous loses its tmpfs), toot/poot would need a tang unlock afterwards. The doc says values 1 and 2 are "for failover of clustering".
  - `vm.oom_kill_allocating_task` (0): kills whoever triggered the OOM instead of scanning for the biggest. Rejected: it kills an innocent small allocator (sshd child, journald).
  - `vm.oom_dump_tasks` (1): keep, the task table in the kernel log is the post-mortem.
  - `vm.overcommit_memory`: 0 heuristic ("refuses obvious overcommits" by comparing the request with total memory plus swap), 1 always, 2 never. With 0/1 an allocation succeeds and the failure shows up later as an OOM kill at page-fault time; with 2 it shows up as `ENOMEM` in the allocator (applications abort instead). Stay at 0 (bootstrap has 1 from the installer profile, harmless for a live image). Mode 2 is meaningless with zram (the zram `disksize` counts as swap in the commit limit, see zswap doc 4a.1). A NixOS discourse user runs `overcommit_memory = 2` on servers (<https://discourse.nixos.org/t/avoid-linux-locking-up-in-low-memory-situations-using-earlyoom/22072>, post 19); not suited to Nix/Rust workloads with large virtual mappings **[INFERENCE]**.
  - `vm.admin_reserve_kbytes` (default `min(3 % of free pages, 8 MB)`): reserve so "the admin can log in and kill a process" under overcommit; leave it.
  - Manual kill: `echo f > /proc/sysrq-trigger` runs the OOM killer once (earlyoom README: this did not work before Linux 5.17 when it freed only graphics memory, <https://github.com/rfjakob/earlyoom>). `kernel.sysrq` is 16 (sync only) here, but writes to `/proc/sysrq-trigger` as root are not subject to that mask **[INFERENCE: kernel behaviour from memory, not read]**; it is the manual recovery path while ssh still answers.

### 3.2 Why it fires late

- It is the last resort: the kernel keeps reclaiming as long as reclaim shows progress. File pages (page cache, executables, libraries) are evicted and refault again and again; the system limps for minutes instead of failing. Chris Down: the OOM killer "is only invoked in situations of dire failure when we've *already* entered a state where the system is severely unhealthy"; swap "may prolong" the thrash before OOM, "you need to opportunistically handle the situation yourself before ever thinking about the OOM killer" (<https://chrisdown.name/2018/01/02/in-defence-of-swap.html>).
- Meta: kernel OOM handling "kicks in too late, resulting in the system entering a livelock for an indeterminate period" (quoted in the nohang README, <https://github.com/hakavlad/nohang>); oomd overview: the kernel "spends an unbounded amount of time swapping pages in and out and evicting the page cache" (<https://facebookmicrosites.github.io/oomd/docs/overview.html>).
- ChromiumOS without swap: "unresponsive for minutes before it eventually OOMs" (quoted in <https://github.com/hakavlad/le9-patch>).
- earlyoom README: the kernel "will swap out the desktop environment, drop the whole page cache and empty every buffer before it will ultimately kill a process" (<https://github.com/rfjakob/earlyoom>).
- **zram makes it worse**: zram is thin-provisioned and advertises its full `disksize` as free swap slots even when RAM is exhausted, so the reclaim-retry heuristic keeps spinning; Cloudflare saw 20-30 minute brownouts with no OOM kill (<https://lore.kernel.org/r/20260303115358.1323188-1-matt@readmodwrite.com>, via `reference/zswap-vs-zram.md` section 1, which also quotes Chris Down's conclusion: pair zram with a userspace OOM manager, <https://chrisdown.name/2026/03/24/zswap-vs-zram-when-to-use-what.html>).
- `memory.high` never OOM-kills; it throttles ("heavy reclaim pressure") and expects "an external process monitors the limited cgroup" (cgroup doc). So limits on a unit turn memory exhaustion into pressure that a userspace killer can see, they do not kill by themselves.
- **PSI** (<https://docs.kernel.org/accounting/psi.html>): `/proc/pressure/memory` and per-cgroup `memory.pressure` report the share of time tasks stalled on memory: `some` (at least one task) and `full` (all non-idle tasks at once, "actual CPU cycles are going to waste ... considered to be thrashing"), averaged over 10/60/300 s, plus pollable triggers. This is the signal every modern userspace killer uses (oomd, lmkd, nohang). `CONFIG_PSI=y` and `# CONFIG_PSI_DEFAULT_DISABLED is not set` in the NixOS 6.18.66 config (kernel config derivation `/nix/store/lx0amlnlx71z4byz3qq1khnj255n1cgc-linux-config-6.18.66`), so PSI is on without `psi=1`.

### 3.3 MGLRU `min_ttl_ms` as a thrash guard

<https://docs.kernel.org/admin-guide/mm/multigen_lru.html>: writing N to `/sys/kernel/mm/lru_gen/min_ttl_ms` protects the working set of the last N ms from eviction; "the OOM killer is triggered if this working set cannot be kept in memory ... an adjustable pressure relief valve". N=1000 usually removes intolerable janks, N=3000 risks premature kills; default 0; documented as the answer for "the majority of laptop and desktop users who do not have oomd". `CONFIG_LRU_GEN=y`, `CONFIG_LRU_GEN_ENABLED=y` here.

Trade-off against oomd: `min_ttl_ms` kills inside the kernel (global `oom_score` choice, immediately when the working set cannot be held), oomd kills by cgroup after a sustained pressure window. On the 1 GiB hosts the earlier doc recommends 1000 (no disk fallback, no time to wait); elsewhere keep 0 so that oomd's cgroup-aware choice and the protections below decide. Revert to 0 if kernel OOM kills appear without PSI evidence **[INFERENCE: the premature-kill risk is from the doc, the host-specific choice is a judgement]**. `le9` (section 4.4) is the out-of-tree predecessor and is disabled by MGLRU.

### 3.4 Cgroup memory controls (the part systemd exposes)

<https://docs.kernel.org/admin-guide/cgroup-v2.html>, with the systemd names from `systemd.resource-control(5)` (<https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html>):

| cgroup file | systemd | Semantics |
|---|---|---|
| `memory.min` | `MemoryMin=` | Hard protection: not reclaimed "under any conditions"; if nothing unprotected is left, the OOM killer runs. |
| `memory.low` | `MemoryLow=` | Best effort: reclaimed only when unprotected cgroups have nothing reclaimable. |
| `memory.high` | `MemoryHigh=` | Throttle + heavy reclaim, never an OOM kill. systemd: "use MemoryHigh= as the main control mechanism". |
| `memory.max` | `MemoryMax=` | Hard limit; OOM killer invoked inside the cgroup. systemd: "the last line of defense". |
| `memory.swap.max`, `memory.zswap.max`, `memory.zswap.writeback` | `MemorySwapMax=`, `MemoryZSwapMax=`, `MemoryZSwapWriteback=` | Swap budget per cgroup. |
| `memory.oom.group` | `OOMPolicy=kill` | Group kill. |
| `memory.pressure` | (read by oomd) | Per-cgroup PSI. |

Protection is hierarchical: "Effective low boundary is limited by memory.low values of ancestor cgroups" and for protection to work "it is generally required to set a corresponding allocation on all ancestors ... (with the exception of the root slice)" (cgroup doc, systemd doc). systemd mounts cgroup2 with `memory_recursiveprot` (observed), which distributes an ancestor's unclaimed protection to its subtree, but the ancestor still needs a non-zero value. Observed: `system.slice/memory.low = 0` while a child has 64M. So a `MemoryLow` on a service under `system.slice` protects nothing until `system.slice` has one **[INFERENCE: from the docs; not measured, check with section 10]**.

Memory events to monitor: `memory.events` `oom`, `oom_kill`, `oom_group_kill`; `/proc/vmstat` `oom_kill`.

## 4. Userspace killers

### 4.1 systemd-oomd

Man pages: <https://www.freedesktop.org/software/systemd/man/latest/systemd-oomd.service.html>, <https://www.freedesktop.org/software/systemd/man/latest/oomd.conf.html>, `ManagedOOM*` in `systemd.resource-control(5)`. Implementation read from systemd v260 (`src/oom/oomd-manager.c`, `oomd-util.c`, <https://github.com/systemd/systemd/tree/v260/src/oom>); the pin is 262.2, differences **[INFERENCE: none expected]**.

How it works:
- Needs cgroup v2, memory accounting on the monitored units (`DefaultMemoryAccounting=` defaults to yes, `systemd-system.conf(5)`), and PSI. It only acts on units whose `ManagedOOMMemoryPressure=` or `ManagedOOMSwap=` is `kill` (or, new in 261, units with `OOMRules=` pointing at an `.oomrule` file with `MemoryPressureAbove=`, `SwapUsageMax=`, `LastingSec=`, `Action=kill-all|kill-by-pgscan|kill-by-swap`).
- It kills **descendants** of the monitored cgroup, never the monitored cgroup itself (unless an ancestor is also monitored); only **leaf cgroups** and cgroups with `memory.oom.group=1` are candidates (man page; `OOMPolicy=` of `systemd.service(5)`: default `stop`, but `continue` for units with `Delegate=`). It sends SIGKILL to every process in the chosen cgroup.
- **Pressure rule**: reads `memory.pressure` `full avg10` of each monitored cgroup every 1 s (`MEM_PRESSURE_INTERVAL_USEC`). A cgroup is a target when avg10 > limit continuously for `DefaultMemoryPressureDurationSec` (default 30 s, a unit may override with `ManagedOOMMemoryPressureDurationSec=` since v257; must be 0 or at least 1 s) and the cgroup had reclaim activity in the last 30 s (`RECLAIM_DURATION_USEC`: if pressure is only refaults of well-behaved processes there is nothing to gain from a kill). Victim: descendant with the highest `pgscan` rate (reclaim activity) then memory usage; `avoid` cgroups last, `omit` never. After a kill it waits 15 s (`POST_ACTION_DELAY_USEC`) to avoid a kill storm from stale counters. Limit default 60 % (`DefaultMemoryPressureLimit=`, overridden per unit by `ManagedOOMMemoryPressureLimit=`). Worst-case time from onset to kill with 80 % / 20 s: roughly 10 s of average ramp + 20 s + 1 s poll **[INFERENCE: derived from the constants]**, i.e. close to the 30 s watchdog on builder/nous.
- **Swap rule**: every 0.15 s (`SWAP_INTERVAL_USEC`), if `MemTotal - MemAvailable` and `SwapTotal - SwapFree` are both above `SwapUsedLimit` (default 90 %) it kills the descendant of a `ManagedOOMSwap=kill` cgroup with the most swap, only candidates holding more than 5 % of total swap (`THRESHOLD_SWAP_USED_PERCENT`). No duration. systemd's own advice: set it on `-.slice`. "Any swap-based actions on systems without swap will be ignored."
- It selects by reclaim activity rather than by size because that "reflects values set in the cgroup memory controller for memory protection (such as memory.low)" (Fedora change, <https://fedoraproject.org/wiki/Changes/EnableSystemdOomd>).
- `ManagedOOMPreference=avoid|omit` (xattr on the cgroup, needs xattr support; honoured only for root-owned cgroups, or for pressure kills when the owner equals the owner of the monitored ancestor): "avoid" = last choice, "omit" = never selected; "recommended to use avoid and omit sparingly". `ManagedOOMMemoryPressure=auto` only stops monitoring that unit, it does not make it immune if an ancestor is `kill`.
- oomd itself ships `MemoryMin=64M`, `MemoryLow=64M`, `OOMScoreAdjust=-900` (unit file in the store). Other shipped scores: journald -250, udevd -1000, coredumpd -1000, `user@.service` +100 (`/nix/store/n33w496...-systemd-262.2/example/systemd/system/`).
- 262 adds `systemd-oomd --dry-run/-n` (log the kill instead of doing it): the way to roll out new thresholds **[INFERENCE: not tried; needs an `ExecStart` override]**. `oomctl dump` shows monitored cgroups and their pressure.
- Docs warnings: swap is "highly recommended" (without it the system livelocks sooner); monitoring `user.slice` only works well when programs run under the user manager so that one scope does not contain "everything" (all of an ssh session lives in one `session-N.scope`: the kill takes the shell and tmux with it). Fedora change FAQ: "How will this work if everything is in the same cgroup? It will not work".
- Recommendations quoted from `systemd-oomd.service(8)`: `ManagedOOMSwap=` on `-.slice`; `ManagedOOMMemoryPressure=` "tends to work better on the cgroups below the root slice"; `system.slice`: the default 60 % "may be acceptable", `user@$UID.service` "may prefer a much lower value like 40 %".

### 4.2 Other daemons

| Daemon | Trigger | Granularity | Notes |
|---|---|---|---|
| earlyoom (<https://github.com/rfjakob/earlyoom>; NixOS `services.earlyoom`) | `MemAvailable` below `-m` % **and** free swap below `-s` % (both, default 10 %); SIGTERM, SIGKILL at half | process, highest `oom_score`; `--prefer/--avoid/--ignore` regexes, `-g` process group | ~2 MiB, `mlockall`, tiny, no PSI, no cgroups. With zram the swap condition is almost never true (thin provisioning keeps free swap high; same blind spot as the kernel, section 3.2) so `-s 100` is needed to act on memory alone **[INFERENCE from "both memory and swap must be below minimum"]**. `-p` sets its own nice -20 / `oom_score_adj` -100. |
| nohang (<https://github.com/hakavlad/nohang>; NixOS `services.nohang`, pin `nixos/modules/services/system/nohang.nix`: `configPath = "basic"|"desktop"|path`, `MemoryMax=100M`) | thresholds on MemAvailable/SwapFree, zram `mem_used_total`, PSI | process, regex-based badness correction, custom actions (`systemctl restart foo`) | Python, 10-17 MiB RSS; configurable but "the documentation is terrible" (its own words); notes ZFS ARC is not in `MemAvailable` (openzfs/zfs#10255). |
| Meta oomd (<https://facebookmicrosites.github.io/oomd/docs/overview.html>) | PSI + cgroup2 rulesets, plugin system | cgroup | The algorithm systemd-oomd is "largely the same" as (Fedora change). Config is JSON; not packaged for NixOS here **[INFERENCE]**. |
| Android lmkd (<https://source.android.com/docs/core/perf/lmkd>) | PSI monitors (partial/complete stall ms), thrashing (workingset refaults), swap utilisation | process by `oom_adj` importance | Replaced the in-kernel low memory killer driver, which "relied on free-memory limits, with no scaling based on the memory pressure" and caused "thrashing and no kills". Android/Fedora both pair this with diskless zram. Not for servers. |
| le9 patch (<https://github.com/hakavlad/le9-patch>) | kernel: `vm.anon_min_kbytes`, `vm.clean_low_kbytes`, `vm.clean_min_kbytes` protect the working set so OOM comes in about a second instead of minutes | kernel | Out-of-tree, "written by an amateur", patches up to 5.15; "enabling multi-generational LRU disables le9 effects" and MGLRU is on here. In-tree replacement: `min_ttl_ms`. Not applicable. |
| cgroup `memory.max` + `OOMPolicy` | kernel | cgroup | Not a daemon; the per-service guardrail (section 3.4). |

### 4.3 Comparison for these hosts

| Criterion | Kernel only | systemd-oomd | earlyoom | nohang |
|---|---|---|---|---|
| Fires before thrash | no | yes (PSI, 20 s window) | yes (thresholds, sub-second) | yes |
| Understands services/cgroups | cgroup only for `memory.max` | yes (reclaim-ranked, `avoid/omit`) | no | partly (regex, cgroup match) |
| zram-aware | no | pressure rule yes; swap rule blind to thin provisioning | no (needs `-s 100`) **[INFERENCE]** | yes (`mem_used_total`) |
| Already in the system | yes | yes (enabled, nothing watched) | no | no |
| False-kill risk | low | Fedora desktop complaints, see 5.1 | medium (kills largest process, e.g. a build, or sshd child) | configurable |
| Cost | 0 | a few MiB, already running | ~2 MiB | 10-17 MiB |

Verdict: use systemd-oomd (cgroup-granular, in the init system the repo is built around, already running, same model Fedora ships with zram), do not add earlyoom/nohang next to it (two killers act on different signals and neither knows about the other's victims). earlyoom is the fallback if a host cannot use cgroup v2, which is not the case here.

## 5. What systemd and the distributions do

### 5.1 Distributions

- **Fedora** (<https://fedoraproject.org/wiki/Changes/EnableSystemdOomd>, Fedora 34, page last updated 2021-03-30 and outdated on the numbers): enabled on all variants; originally `ManagedOOMMemoryPressure=kill` at 50 % on `user@.service` plus `ManagedOOMSwap=kill` on `-.slice` at 90 %. Current rawhide systemd package (<https://src.fedoraproject.org/rpms/systemd/blob/rawhide/f/10-oomd-defaults.conf>, `10-oomd-per-slice-defaults.conf`, `10-oomd-app-slice-swap-defaults.conf`): `DefaultMemoryPressureDurationSec=20s`; `ManagedOOMMemoryPressure=kill` at `80%` on per-slice drop-ins; swap kill only on `app.slice` ("so that session.slice (GNOME Shell, etc.) is never a candidate"). Why: complaints that oomd was "way too aggressive" on desktops (<https://pagure.io/fedora-workstation/issue/358>): maintainers removed the swap-based policy because "the Fedora's default swap configuration was small", moved the pressure rule from the whole user manager to per-slice, then raised the limit 50 % to 80 % (<https://github.com/NixOS/nixpkgs/pull/225747> quotes the same commit). Also: "Omit/avoid exists ... but I don't believe anyone sets it" (anitazha in the same issue). zram: 100 % of RAM capped at 8 GB, 20 s oomd (<https://fedoraproject.org/wiki/Changes/Scale_ZRAM_to_full_memory_size>, via zswap doc).
- **Ubuntu**: Desktop ships oomd enabled since 22.04, Server does not install it (secondary source: <https://www.opsresolve.com/kb/diagnosing-systemd-oomd-kills-before-the-kernel-oom-killer-fires>; Ubuntu uses 50 %/20 s on user slices and disabled the swap kill, same source). Ubuntu 26.10 disables the whole-user-session pressure kill and lowers OOM scores of critical desktop services instead, because "systemd-oomd does not use the same OOM priority scores as the kernel. It could then terminate a critical desktop service based on memory pressure alone" (<https://discourse.ubuntu.com/t/improving-ubuntu-desktop-stability-under-memory-pressure/87945>).
- **NixOS**: `systemd.oomd.enable` default true, no slice monitored; the slice options copy Fedora's 80 % (nixpkgs PR #225747 "monitor some slices by default" was closed; its author notes it was implemented in #273921, not read). The module is read below (6.1).

### 5.2 Lessons carried into the proposal

1. Pressure rule at 80 % for 20 s, per slice, not on the whole system (Fedora's end state).
2. Kill granularity is a cgroup: where interactive sessions share one scope, add structure (`systemd-run --user --scope` per workload) or accept losing the session.
3. Swap rule only as a backstop, and only meaningful when swap is not tiny.
4. Never rely on `avoid/omit` alone: pair it with `OOMScoreAdjust` for the kernel killer (oomd and the kernel use different signals).
5. Whatever a server does, its management plane (sshd, logind, networkd, journald) must be excluded from both killers.

### 5.3 Mapping to the machine types

| Machine type | Hosts | What matters | Choice |
|---|---|---|---|
| Build server | builder (16 GiB, zswap + 4 GiB disk) | Builds are restartable (hourly `build-next`, Nix retries) and the biggest memory users; the host must stay reachable and keep the Nix store DB alive. Eval runs in `build-next.service`, builds in `nix-daemon.service`. | Builds are the preferred victim; limit both units; pressure rule on `system.slice`. |
| Dev workstation VM | devlin (8 GiB, zswap + disk) | Interactive; editor servers (vscode-server node, rust-analyzer) and cargo run in the user's ssh scopes; nix builds are occasional. | `user.slice` rule at 80 % (Fedora's end state), lower nix-daemon share. |
| Agent-session host, tmpfs root | nous (8-16 GiB, zram only, no persistent writes) | One uid runs many agent processes in one ssh scope; tmpfs content is unreclaimable; a reboot loses `/srv/projects`. | `agents.slice` + `agent-run` so oomd kills one run; caps on tmpfs stay; keep the watchdog in mind. |
| 1 GiB cloud VMs | toot, poot (LUKS, zram only, tang servers) | zram without a killer is the failure case; a reboot means a tang unlock; 1/8 OCPU burst. | Fedora's zram model (zram 100 % + oomd), tight nix-daemon, MGLRU 1000, no `panic_on_oom`. |
| Cloud VM, unknown RAM | gale | Same plumbing as toot, possibly 10x the memory. | Percent-based shared defaults, no micro tuning. |
| Bare metal ZFS | beta | No swap at all; ARC is not in `MemAvailable`. | Add zram (nothing on disk, no key issue) so anonymous memory has a reclaim path; oomd as everywhere. |
| Live installer | bootstrap (RAM image, installs to the micro shape) | Diskless; the install copies the closure through RAM; the operator re-runs on failure. | Shared defaults, zram as is. |

## 6. NixOS mapping

Read from the pin: `nixos/modules/system/boot/systemd/oomd.nix`, `services/system/earlyoom.nix`, `nohang.nix`, `nix-daemon.nix`, `tests/systemd-oomd.nix`, `profiles/installation-device.nix`.

### 6.1 systemd.oomd.*

| Option | Default | Effect |
|---|---|---|
| `enable` | **true** | Adds `systemd-oomd.service/.socket`, user `systemd-oom`, `/etc/systemd/oomd.conf` from `settings.OOM`. |
| `enableRootSlice` | false | `-.slice`: `ManagedOOMMemoryPressure=kill`, `ManagedOOMMemoryPressureLimit = mkDefault "80%"`. |
| `enableSystemSlice` | false | Same on `system.slice`. |
| `enableUserSlices` | false | Same on `user.slice` **and** a type-level drop-in `/etc/systemd/user/slice.d/overrides.conf` (`ManagedOOMMemoryPressure=kill`, `ManagedOOMMemoryPressureLimit=80%`, hard-coded, not an option) for every slice of the user manager (`app.slice`, `session.slice`, `background.slice`, own slices). Drop-ins override unit files, so a limit set in a user slice unit file is overridden by this 80 %. |
| `settings.OOM` | `{ }` | Freeform `oomd.conf` `[OOM]` (`SwapUsedLimit`, `DefaultMemoryPressureLimit`, `DefaultMemoryPressureDurationSec`, `PrekillHookTimeoutSec`). `extraConfig` is a renamed alias. |

Gotchas: (1) the slice limit (80 %) is set explicitly on the slice, so `settings.OOM.DefaultMemoryPressureLimit` does not apply to these three slices (only to units that set `ManagedOOMMemoryPressure=kill` without a limit); `DefaultMemoryPressureDurationSec` applies to all. (2) The module never sets `ManagedOOMSwap`, so `SwapUsedLimit` does nothing until a unit/slice sets it (`systemd.slices."-".sliceConfig.ManagedOOMSwap = "kill"`). (3) `psi=1` and `Default*Accounting` are not needed (section 3.2, `DefaultMemoryAccounting` defaults to yes; NixOS already sets `DefaultIOAccounting`/`DefaultIPAccounting`).

### 6.2 Other options and per-unit settings

- `services.earlyoom.{enable, freeMemThreshold (10), freeMemKillThreshold, freeSwapThreshold (10), freeSwapKillThreshold, enableNotifications, killHook, reportInterval, extraArgs}` (arguments are separate list items; a user reported `--avoid '<regex>'` as one string failing, discourse 22072 post 17).
- `systemd.services.<n>.serviceConfig`: `ManagedOOMSwap`, `ManagedOOMMemoryPressure`, `ManagedOOMMemoryPressureLimit`, `ManagedOOMMemoryPressureDurationSec` (257+), `ManagedOOMPreference`, `OOMScoreAdjust`, `OOMPolicy`, `MemoryMin/Low/High/Max/SwapMax`. Units that exist upstream (sshd is NixOS-generated, `systemd-logind` etc. are upstream) accept these as drop-ins; `oomd.nix` already does this for sshd/logind.
- `systemd.slices.<n>.sliceConfig` (`-` is the root slice), `systemd.user.slices.<n>` for user-manager slices, `systemd.user.units`.
- `boot.kernel.sysctl`, `boot.kernel.sysfs` (e.g. `kernel.mm.lru_gen.min_ttl_ms`, `config/sysfs.nix`), `boot.kernelParams`.
- `systemd.settings.Manager` (`DefaultOOMPolicy`, `DefaultOOMScoreAdjust`, `Default*Accounting`, `RuntimeWatchdogSec`).

### 6.3 nix-daemon

- The pin's module sets only `CPUSchedulingPolicy`, `IOSchedulingClass`, `IOSchedulingPriority` on `nix-daemon.service` (verified from the generated unit); the unit shipped by the Nix package adds `KillMode=process`, `LimitNOFILE`, `TasksMax` and an empty `Delegate=`. There is **no** `OOMScoreAdjust`, no memory limit, no `Delegate`.
- Builds run inside the `nix-daemon.service` cgroup (each client connection is a forked worker, builders are its children), the evaluator of `nix build` / `nix-build` runs in the **client's** cgroup (here `build-next.service` or the user's session scope; confirmed by zimbatm/arianvp in <https://github.com/NixOS/nixpkgs/pull/339310>: "the evaluation happens on the client").
- Because it is one leaf cgroup, oomd can only kill the whole `nix-daemon.service` (all builds of all clients, daemon included): <https://github.com/NixOS/nix/issues/10374> ("the whole nix-daemon.service will be killed"). The service is socket-activated (`nix-daemon.socket`), so it restarts on the next connection **[INFERENCE from `systemd.sockets.nix-daemon.wantedBy` in the module]**.
- The setting `use-cgroups` (experimental feature `cgroups`, default false, <https://nix.dev/manual/nix/latest/command-ref/conf-file>) puts builds in sub-cgroups; nixpkgs PR #339310 added `Delegate` to the module for it ("ensure the OOM killer only targets the offending derivation and not the entire service") but the pin's module does not set it (grep). With `Delegate=yes`, `OOMPolicy` defaults to `continue` and only a leaf is killed (arianvp, same PR). arianvp's criticism: oomd limits can only be set on `nix-daemon.service`, and nix-daemon itself may be killed when a build is the culprit. **Not recommended yet** (experimental, needs Delegate, untested here); candidate follow-up on builder: `nix.settings.use-cgroups = true`, experimental feature `cgroups`, `systemd.services.nix-daemon.serviceConfig.Delegate = "yes"`.
- What others do: srvos sets `systemd.services.nix-daemon.serviceConfig.OOMScoreAdjust = lib.mkDefault 250` ("100 is the default for user slices and 500 is systemd-coredumpd@. We rather want a build to be killed than our precious user sessions as builds can be easily restarted", <https://github.com/nix-community/srvos/blob/main/nixos/common/nix.nix>) and batch/idle scheduling; a NixOS discourse user put nix-daemon in its own slice with `ManagedOOMMemoryPressure=kill` at 50 % and `OOMScoreAdjust = 1000` (<https://discourse.nixos.org/t/nix-build-ate-my-ram/35752>), Mic92 recommends `OOMScoreAdjust` there; a Pi builder uses 60 %/40 % slice limits and `ManagedOOMPreference=avoid` on sshd and tailscaled (<https://cdmckay.org/stop-your-raspberry-pi-nixos-builds-from-crashing/>; note it puts zram above disk swap, which `reference/zswap-vs-zram.md` rejects).
- `OOMPolicy`: services default to `stop` (unit stopped after any OOM kill in it). For nix-daemon (`KillMode=process`) that would stop only the main process and leave builders orphaned in the cgroup **[INFERENCE from KillMode semantics]**; `continue` just logs and lets the single killed build fail. Hence `OOMPolicy = "continue"`.
- sshd: OpenSSH (portable `platform-listen.c`, `openbsd-compat/port-linux.c`) calls `oom_adjust_setup()` before listening (writes -1000 to `/proc/self/oom_score_adj`, remembers the old value) and `oom_adjust_restore()` in every forked child. So the listener is already unkillable and sessions get the value sshd had at start. A NixOS answer recommends `OOMScoreAdjust = -1000` on the unit (<https://discourse.nixos.org/t/ensuring-sshd-is-never-oomd/29930>): with that the saved value is -1000 too, so every ssh session, shell and agent would be unkillable. Don't.
- Logins: with PAM the session (sshd child, shell, everything started in it) runs in `user-<uid>.slice/session-N.scope` registered by logind, not in `sshd.service` **[INFERENCE: standard pam_systemd behaviour]**. That is why `user.slice` monitoring decides what happens to interactive work, and why `ManagedOOMPreference` on sshd only protects the listener.

## 7. What other people do (links)

- NixOS: "Nix build ate my RAM" (<https://discourse.nixos.org/t/nix-build-ate-my-ram/35752>): separate nix-daemon slice + `OOMScoreAdjust=1000`; earlyoom with `--prefer/--avoid` (post 5 there, and <https://discourse.nixos.org/t/avoid-linux-locking-up-in-low-memory-situations-using-earlyoom/22072>); `systemd.oomd.enableUserSlices = true` with zram (same thread, post 11); sshd (<https://discourse.nixos.org/t/ensuring-sshd-is-never-oomd/29930>); raising nix-daemon memory limits (post 8 of 22072); srvos; cdmckay Pi post.
- Fedora, Ubuntu: section 5.1.
- Chris Down: <https://chrisdown.name/2018/01/02/in-defence-of-swap.html> (swap = equality of reclaim; `memory.low`; fail fast by killing non-critical processes before the OOM killer), <https://chrisdown.name/2026/03/24/zswap-vs-zram-when-to-use-what.html>.
- Meta: <https://facebookmicrosites.github.io/oomd/docs/overview.html>, case study <https://facebookmicrosites.github.io/oomd/docs/oomd-casestudy.html> (linked from the Fedora change; not read).
- Android: <https://source.android.com/docs/core/perf/lmkd>.
- systemd: <https://systemd.io/PRESSURE/> (services can watch PSI themselves with `MemoryPressureWatch=`; systemd's own daemons release caches on pressure), the NixOS test `nixos/tests/systemd-oomd.nix` (`tail /dev/zero` in a slice with `ManagedOOMMemoryPressureLimit=10%`, `DefaultMemoryPressureDurationSec=1s`) is a ready recipe for a repo VM test.

## 8. Per-host recommendation

Values are percentages of RAM unless stated; **[INFERENCE]** on all numbers (no source gives them for these hosts), tune with the measurements of section 10.

| Host | Pressure rule | Swap rule | nix-daemon (High / Max) | Protected units | Extras |
|---|---|---|---|---|---|
| bootstrap | shared: `system.slice`, `user.slice` 80 % / 20 s | shared (90 %, root slice) | shared 70 / 90 | shared set | none; install on the micro shape re-runs if killed. `zram 50 %` unchanged (do not raise: image is also used on larger shapes) |
| builder | shared | shared | 70 / 90 (as in `oomd.nix`) | shared set | `build-next.service` 40 / 50; keep MGLRU 0; keep the 30 s watchdog but know it is the same order as oomd's window |
| devlin | shared (user-slice kills are the point) | shared | 50 / 70 | shared set | none |
| nous | shared + `agents.slice` (60 / 75 %) with `agent-run` | shared (see tmpfs caveat) | 50 / 70 | shared set | keep tmpfs caps; consider lowering them if oomd kills without freeing memory; consider `RuntimeWatchdogSec` > 30 s (section 9.2) |
| toot, poot | shared | `SwapUsedLimit` 70 % | 40 / 55, `MemorySwapMax` 25 % | shared set | zram 100 %, MGLRU `min_ttl_ms=1000`, journald caps; build elsewhere (`nix.settings.max-jobs = 0`, `reference/zswap-vs-zram.md` 4b.4) |
| gale | shared | shared | shared 70 / 90 | shared set | RAM unknown: if it is 1-2 GiB treat like toot (import `oci-micro.nix`) |
| beta | shared | shared once zram exists | shared 70 / 90 | shared set | add zram 50 % (`zswap.enabled=0`, `vm.page-cluster=0`), measure ARC and cap `zfs_arc_max` if needed |

Reasons worth stating:
- **beta ARC**: in the pin ZFS is 2.4.5; with `zfs_arc_max = 0` the ARC limit is "the larger of all_system_memory - 1 GiB and 5/8 x all_system_memory" (OpenZFS docs, <https://openzfs.github.io/openzfs-docs/Performance%20and%20Tuning/Module%20Parameters.html>), i.e. most of RAM; ARC shrinks under pressure but is not part of `MemAvailable` (nohang README), so the oomd swap rule over-reports "memory used" and nohang/earlyoom-style tools mis-judge. Cap it if services on beta need predictable RAM (`boot.extraModprobeConfig = "options zfs zfs_arc_max=<bytes>"`, needs the real RAM size, so not set here).
- **nous tmpfs**: files are RAM nothing can reclaim (3.1). `size=50%` root + 25 % `/tmp` + 25 % `/dev/shm` add up to the whole RAM by design (comment in `nous/default.nix`); only used pages count, zram holds the rest. Nothing to change unless a kill storm shows memory staying used after kills (`free -m`, `df -h /tmp /`).
- **nous and the swap rule**: with zram-only and shmem swapped to zram, `ManagedOOMSwap=kill` may pick a cgroup whose swap is tmpfs data; killing it does not free that memory. oomd waits 15 s between pressure kills but the swap rule has no such delay in the code read **[INFERENCE: I did not trace post-kill handling for the swap path]**. If it misbehaves on nous, set `systemd.slices."-".sliceConfig.ManagedOOMSwap = lib.mkForce "auto"` there.
- **watchdog**: `modules/health/default.nix` sets `RuntimeWatchdogSec = mkDefault "30s"`. A plain `systemd.settings.Manager.RuntimeWatchdogSec = "90s";` in nous gives oomd room; not set in the proposal because it changes the health gate semantics **[decision for the maintainer]**.

## 9. Proposed configuration

All code below evaluated with `system.extendModules` (shared module on bootstrap, builder, devlin, nous (with `oomd.nix` disabled), toot, gale, beta; host files on their hosts). Not built, not booted.

### 9.1 (a) Shared module: `modules/oom.nix` (new)

Add `./oom.nix` to the `imports` of `modules/default.nix` (it is imported by every `<host>.nix` through `./modules`), delete `modules/oomd.nix` and the `../../oomd.nix` import in `modules/personality/nous/default.nix` (plus the comment in its limits section that points at it).

```nix
# Out-of-memory handling for every host.
{ lib, ... }:
let
  # Protection of the units that keep a host reachable and diagnosable.
  # ManagedOOMPreference=omit: systemd-oomd never selects the unit. The kernel OOM killer does not read it, so the units
  # with a small footprint also get a low OOMScoreAdjust (systemd-oomd ships -900, journald -250, udevd -1000).
  # MemoryLow: reclaim takes from other units first. It is only effective when the parent slice has a MemoryLow of its own
  # (system.slice, below).
  protected = {
    ManagedOOMPreference = "omit";
    MemoryLow = "32M";
  };
  tiny = protected // {
    OOMScoreAdjust = -900;
  };
in
{
  systemd.oomd = {
    # enable is on by default in nixpkgs, but nothing is watched until a slice opts in. Pressure rule: a slice whose
    # memory pressure (PSI full avg10) stays above 80% for 20 s loses its descendant with the most reclaim activity.
    # The 80% is nixpkgs' default for these slices; the Default* limit of oomd.conf does not apply to them.
    enableSystemSlice = true;
    enableUserSlices = true;
    settings.OOM.DefaultMemoryPressureDurationSec = "20s";
  };

  # Swap rule, the backstop: memory and swap both above SwapUsedLimit (90%) kills the biggest swap user, on any slice.
  # Ignored on a host without swap.
  systemd.slices."-".sliceConfig.ManagedOOMSwap = "kill";

  # sshd: no OOMScoreAdjust. sshd sets its own listener to -1000 and gives every session the value it started with, so a
  # value here would also reach the login shells.
  systemd.services.sshd.serviceConfig = protected;
  systemd.services.systemd-journald.serviceConfig = protected;
  systemd.services.systemd-logind.serviceConfig = tiny;
  systemd.services.systemd-networkd.serviceConfig = tiny;
  systemd.services.systemd-resolved.serviceConfig = tiny;

  # The protection above and the 64M of systemd-oomd itself must fit in the parent: 5 x 32M + 64M.
  systemd.slices.system.sliceConfig.MemoryLow = "224M";

  # Builds are the first victim: the kernel prefers them (the user@ service has 100, srvos uses 250 for the same reason),
  # a runaway build is throttled and then killed inside its own cgroup, and a killed build does not stop the daemon.
  systemd.services.nix-daemon.serviceConfig = {
    OOMScoreAdjust = 250;
    OOMPolicy = "continue";
    MemoryHigh = lib.mkDefault "70%";
    MemoryMax = lib.mkDefault "90%";
  };
}
```

Generated (builder, from eval): `nix-daemon.service` gets `MemoryHigh=70% MemoryMax=90% OOMPolicy=continue OOMScoreAdjust=250`; `systemd-logind.service` `ManagedOOMPreference=omit MemoryLow=32M OOMScoreAdjust=-900`; `system.slice` `ManagedOOMMemoryPressure=kill ManagedOOMMemoryPressureLimit=80% MemoryLow=224M`; `-.slice` `ManagedOOMSwap=kill`.

### 9.2 (b) Per-host overrides

**bootstrap**: nothing (shared module applies). Leave zram at the default 50 %.

**builder** (`modules/personality/builder/default.nix`, add):

```nix
  # nix-build evaluates ci.nix in this unit, outside the cgroup of the nix-daemon that runs the builds.
  systemd.services.build-next.serviceConfig = {
    MemoryHigh = "40%";
    MemoryMax = "50%";
  };
```
`build-next` already notifies on failure (`notify.failure = "alert"`), so a limit kill raises the alert. Check real needs with `systemctl show build-next -p MemoryPeak` before tightening **[INFERENCE: sizes unmeasured]**.

**devlin** (`modules/personality/devlin/default.nix`, add):

```nix
  # Interactive host: leave room for the editor and the shell next to a build.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "50%";
    MemoryMax = "70%";
  };
```

**nous** (`modules/personality/nous/default.nix`: remove `../../oomd.nix` from `imports`, and in the limits comment replace "Memory pressure is oomd's job (../../oomd.nix)" by "(../../oom.nix)"; add):

```nix
  # Interactive host: leave room for the shell next to a build.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "50%";
    MemoryMax = "70%";
  };

  # One cgroup per agent run (agent-run <command>): MemoryHigh and systemd-oomd then act on that run instead of on the
  # whole ssh session scope, which also holds the shell and tmux. The pressure rule (80%, 20 s) comes from
  # systemd.oomd.enableUserSlices, which puts it on every slice of the user manager.
  systemd.user.slices.agents = {
    description = "Agent runs";
    sliceConfig = {
      MemoryHigh = "60%";
      MemoryMax = "75%";
    };
  };
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "agent-run" ''
      exec ${lib.getExe' config.systemd.package "systemd-run"} --user --scope --quiet --collect --slice=agents.slice -- "$@"
    '')
  ];
```
(`pkgs`, `lib`, `config` are already arguments of that file; `environment.systemPackages` already has a definition there, the list merges.) Use it as `agent-run claude` / `agent-run omp`; the existing `wrapProgram` wrappers stay. Untested at runtime: `systemd-run --user` needs the user manager and `XDG_RUNTIME_DIR` of the ssh login **[INFERENCE]**.

**toot, poot**: new `modules/personality/oci-micro.nix`, imported by `toot/default.nix` and `poot/default.nix` (`imports = [ ../oci.nix ../oci-micro.nix ];`):

```nix
# The Always Free E2.1.Micro (1 GB RAM, 1/8 OCPU, zram only).
{ ... }:
{
  # Fedora's model: virtual size = RAM, only valid because systemd-oomd watches the slices (modules/oom.nix).
  zramSwap.memoryPercent = 100;
  # Swap is small here: act at 70% instead of 90%.
  systemd.oomd.settings.OOM.SwapUsedLimit = "70%";
  # No disk fallback: when the working set of the last second cannot be held, the kernel kills instead of thrashing.
  boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 1000;
  # zram memory is not charged to the cgroup, so the share of RAM is capped directly.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "40%";
    MemoryMax = "55%";
    MemorySwapMax = "25%";
  };
  services.journald.settings.Journal = {
    SystemMaxUse = "64M";
    RuntimeMaxUse = "32M";
  };
}
```
The remaining 1 GiB tuning (`zswap.enabled=0`, swappiness, `min_free_kbytes`, dirty caps, `max-jobs = 0`) is in `reference/zswap-vs-zram.md` 4b.3/4b.5; fold both consistently (that doc puts them in `oci.nix`; with this file they can live here and keep gale generic).

**gale**: nothing now. If its RAM turns out to be 1-2 GiB, add `../oci-micro.nix` to its imports.

**beta** (`modules/personality/beta/default.nix`, add):

```nix
  # No swap at all today. zram: nothing reaches the encrypted disks, nothing to unlock (and no swap on ZFS).
  zramSwap.enable = true;
  boot.kernelParams = [ "zswap.enabled=0" ];
  boot.kernel.sysctl."vm.page-cluster" = 0;
```
(`boot.kernelParams` lists merge with the existing `nohibernate`.)

### 9.3 Reconciling with `modules/oomd.nix`

| Item in `oomd.nix` | Decision | Why |
|---|---|---|
| `boot.kernelParams = [ "psi=1" ]` | **drop** | `CONFIG_PSI=y`, `PSI_DEFAULT_DISABLED` unset on 6.18.66. |
| `systemd.oomd.enable = true` | **drop** (default is true) | nixpkgs default. |
| `enableRootSlice = true` | **drop** | systemd advises pressure rules below the root slice; `system.slice` + `user.slice` cover everything that runs here (`hyperv.slice`, `machine.slice`, `init.scope` are tiny **[INFERENCE]**); a root-level pressure kill is a third overlapping rule that may pick any leaf. The root slice is used for the swap rule only, as systemd recommends. |
| `enableSystemSlice`, `enableUserSlices` | **keep** | same, now on every host. |
| `DefaultMemoryPressureLimit = "60%"` | **drop** | dead: the slices carry 80 %. Pressure limit is the nixpkgs default 80 % (Fedora's end state). |
| `DefaultMemoryPressureDurationSec = "20s"` | **keep** | Fedora's duration (`10-oomd-defaults.conf`). |
| `systemd.settings.Manager.Default{CPU,IO,Memory,Tasks}Accounting = true` | **drop** | Memory/Tasks default yes, CPU accounting setting has no effect in 262 (`systemd-system.conf(5)`), IO/IP are set by NixOS. |
| `systemd-logind` / `sshd` `MemoryLow = "64M"` | **change** | now 32M each, plus journald, networkd, resolved, plus `MemoryLow` on `system.slice` (otherwise ineffective) plus `ManagedOOMPreference=omit` and `OOMScoreAdjust` (logind etc. only; never sshd). |
| `nix-daemon` `MemoryHigh = 70%`, `MemoryMax = 90%` | **keep as the default**, per-host overrides; add `OOMScoreAdjust=250` and `OOMPolicy=continue`; `lib.mkDefault` so overrides need no `mkForce`. |
| (new) | `ManagedOOMSwap=kill` on `-.slice` | makes `SwapUsedLimit` do something. |

### 9.4 Alternatives considered

- `enableRootSlice` instead of the two slices: simpler, but one pressure number for everything; candidates are all leaves; rejected above.
- A dedicated `nix-daemon.slice` with its own oomd rule (discourse 35752): equivalent to the `MemoryHigh`/PSI chain already on `system.slice`; only worth it if nix-daemon must get a limit different from the rest of `system.slice` **[INFERENCE]**.
- `services.earlyoom`: section 4.3.
- `panic_on_oom`, `oom_kill_allocating_task`, `overcommit_memory=2`: section 3.1.
- `use-cgroups` per-build cgroups: section 6.3.
- `ManagedOOMPreference=avoid` instead of `omit`: `avoid` still lets oomd kill the unit when nothing else is a candidate; for the management plane, a leak there is better handled by the kernel's score and a restart (`Restart=` on those units) than by a kill decided on memory pressure elsewhere **[INFERENCE]**.

## 10. Rollout and verification

Rollout order: builder or devlin first (reachable, restartable), then nous, then toot/poot one at a time (peer has the tang), gale, beta (needs a reboot only for `zswap.enabled=0`, nothing else). `systemd.oomd` changes need `daemon-reload`, which `switch-to-configuration` does.

Per host after switch:
```sh
systemctl status systemd-oomd; oomctl                       # monitored cgroups: system.slice, user.slice, -.slice (swap)
systemctl show system.slice -p ManagedOOMMemoryPressure -p ManagedOOMMemoryPressureLimit -p MemoryLow
systemctl show -- -.slice -p ManagedOOMSwap
systemctl show sshd systemd-logind -p ManagedOOMPreference -p MemoryLow -p OOMScoreAdjust
cat /proc/$(pgrep -o -x sshd)/oom_score_adj                 # -1000 (OpenSSH sets it itself)
cat /proc/self/oom_score_adj                                # in an ssh session: 0 (not -1000)
cat /sys/fs/cgroup/system.slice/memory.low /sys/fs/cgroup/system.slice/sshd.service/memory.low
systemctl show nix-daemon -p OOMScoreAdjust -p MemoryHigh -p MemoryMax -p OOMPolicy
cat /proc/pressure/memory; swapon --show; zramctl
```
After an incident: `journalctl -u systemd-oomd -b`, `journalctl -k -b | grep -iE 'out of memory|oom-kill|killed process'`, `cat /sys/fs/cgroup/<unit>/memory.events`, `grep oom_kill /proc/vmstat`, `systemctl show <unit> -p Result` (`oom-kill`).

Measure before tuning the percentages (week of normal use): `systemctl show nix-daemon build-next -p MemoryPeak`, `memory.peak` of the user slice, PSI avg10 (`/proc/pressure/memory`) maxima, `zramctl` DATA vs COMPR vs TOTAL.

Safe test on a scratch host (bootstrap is ideal, also the NixOS VM test pattern in the pin): `systemd-run --user --scope --slice=agents.slice -p MemoryHigh=64M tail /dev/zero` (should be killed by pressure after about 20-30 s or by `MemoryMax`), and for the kernel path a unit with `MemoryMax=` far below its use. Do not run on toot/poot while they serve tang peers.

## 11. Open points

- RAM of gale and beta, and of nous (8-16 GiB), is not in the repo; the proposal is percentage based for that reason. The micro tuning is only for toot/poot.
- Percentages (`80 % / 20 s`, `70/90`, `50/70`, `40/55`, `60/75`, `224M`, `32M`) are starting points, not measured.
- `OOMRules=`/`.oomrule` (systemd 261+) could replace the slice-level pressure rule with per-unit rules (for example a `LastingSec` of 5 s on `agents.slice`); not used because the 262 NixOS integration is only the old `ManagedOOM*` properties.
- Per-build cgroups for Nix (`use-cgroups` + `Delegate=yes`) would let oomd kill one build instead of the daemon; try on builder later.
- The watchdog interplay on nous/builder is a maintainer decision.
