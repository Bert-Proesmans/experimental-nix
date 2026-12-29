# zswap vs zram: reference

> **Dated:** a record of December 2026. The hosts, values and file names of this repository have changed since; read the configuration for the current state.

- Primary source: Chris Down, "Debunking zswap and zram myths", <https://chrisdown.name/2026/03/24/zswap-vs-zram-when-to-use-what.html>, published 2026-03-24 (kernel code quoted there is from Linux 6.19).
- Kernel docs: <https://docs.kernel.org/admin-guide/mm/zswap.html>, <https://docs.kernel.org/admin-guide/blockdev/zram.html>
- NixOS: <https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/config/zram.nix> (read from master on 2026-12-10).
- Items marked **[INFERENCE]** were not read in a source; they are deductions or recollection and must be verified.

## 1. Author's recommendations

TL;DR (verbatim): **"If in doubt, prefer to use zswap. Only use zram if you have a highly specific reason to."**

### Use zswap when
- Default choice, including any host with a disk (SSD/NVMe) available for swap. Desktop, laptop, server.
- Reasoning: zswap sits in front of disk swap, compresses pages in RAM, and tiers cold pages to disk automatically via the kernel's reclaim path. The kernel knows which pool pages are hot/cold, degrades gracefully, rejects incompressible pages to disk, handles hibernation transparently, and is charged to cgroups (zram memory is not).
- Author's production data: Instagram (Django) with disk swap + zswap got ~5:1 compression and up to 25% *fewer* disk writes than no swap at all; zswap has "consistently reduced OOMs, cut disk write pressure" without manual intervention. Disk swap is still worthwhile with lots of RAM (<https://chrisdown.name/2018/01/02/in-defence-of-swap.html>).
- Per-cgroup `memory.zswap.writeback=0` (kernel 6.8+) prevents disk swap I/O for chosen cgroups while keeping zswap, so latency-sensitive services can be zswap-only and others use full tiering.

### Use zram when (narrow cases)
- Embedded / no disk at all (self-contained, hard limit is predictable, a feature there).
- Deliberately diskless by design (Fedora, Android): then there is only one swap device, so no LRU inversion.
- Security requirement that private data (keys, tokens, browser state) never reach persistent storage (Fedora's reason; swap encryption is the alternative but adds key-management complexity).
- Always pair with a userspace OOM manager (systemd-oomd, earlyoom; Android uses lmkd). Without it the kernel OOM killer can leave the system hung for minutes, or never fire (see Cloudflare report below).
- Avoid on servers: zram memory is not charged to any cgroup, breaking isolation and pressure signals ("a hard blocker for zram adoption at a number of organisations").

### Use neither / avoid
- **Do not run zram alongside disk swap** if at all possible: causes LRU inversion (section 3).
- zram-only (no disk, no userspace OOM daemon) is the worst case: hard limit without clean kill; hangs or brownouts.
- Swap on zram is "increasingly unsupported upstream": Christoph Hellwig and Johannes Weiner (lore.kernel.org links in article) want zswap to become the single compressed-swap implementation; backing-store-less zswap ("virtual swap spaces", Nhat Pham, <https://lwn.net/Articles/1059201/>) is in progress and would remove the last diskless use case for zram. Not yet merged as of the article.
- Not worth doing for "SSD wear": the author calls this folly. zram-only locks anon pages in RAM, forcing page-cache eviction (rereads / dirty writeback), so total disk I/O can *increase*. Modern SSDs (150-600 TBW consumer) make wear largely moot except cheap eMMC.

### Other claims from the article
- zram readahead mismatch: `vm.page-cluster` defaults to 3 (2^3 = 8 pages read per fault); zram pages have no locality so this pollutes the swap cache. Other block-layer assumptions are not tunable.
- Incompressible data: zswap rejects poorly compressing pages (counter `reject_compress_poor` in `/sys/kernel/debug/zswap/`) and sends them to disk; zram compresses everything (tracked in `huge_pages` stat), even 4 KB -> 3.9 KB.
- zram brownout: Cloudflare (Matt Fleming, March 2026, <https://lore.kernel.org/r/20260303115358.1323188-1-matt@readmodwrite.com>) 20-30 min brownouts with no OOM kill. `should_reclaim_retry()` counts free swap slots; zram is thin-provisioned and advertises full size even when RAM is exhausted, so direct reclaim spins forever.
- Fedora sizes zram at 100% of RAM capped at 8 GB, betting on ~3:1 compression, thin provisioning, and systemd-oomd watching PSI (<https://fedoraproject.org/wiki/Changes/Scale_ZRAM_to_full_memory_size>). Fedora's goal is no disk swap (<https://fedoraproject.org/wiki/Changes/SwapOnZRAM>), so zswap was never a candidate.
- zswap performance cliff: at `max_pool_percent` limit `zswap_store()` rejects; with writeback enabled (default) the page goes directly to disk, bypassing the cache, while `shrink_worker()` evicts asynchronously. With cgroup writeback disabled the page returns to the active list (can loop pathologically with incompressible data and no disk fallback). In practice at Meta the limit is rarely hit because the dynamic shrinker keeps the pool in check; laptops may see it more.

## 2. Implementation background

### zswap
- Compressed cache for swap pages, in the swap-out path (`swap_writeout()` calls `zswap_store()` first; falls back to `__swap_writepage()` if it declines). Not a block device; requires a real backing swap device (a swapfile/partition) to evict to. Without one, zswap has nowhere to write back. (Article: it is "architecturally a cache in front of disk swap".)
- Pool: zsmalloc-managed, grows on demand, not preallocated. Swap entry -> zsmalloc handle mapping via an xarray per swap type. Pages are decompressed on swap-in fault; compressed entry freed when swap_map count reaches 0 (kernel doc).
- LRU: when the pool is full, evicts on an LRU basis to the backing swap device (kernel doc).
- Two shrinkers (article):
  1. Dynamic shrinker (`zswap_shrinker_count/scan`), invoked by kswapd/direct/proactive reclaim (e.g. Senpai) independent of pool limits. Evicts based on recent disk swap-in rate (`nr_disk_swapins`) and compression ratio. Disabled by default in the kernel doc; enabled with `zswap.shrinker_enabled=Y` or `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON`.
  2. Limit-based `shrink_worker()`, queued when the pool limit is hit. This is the cliff.
- `max_pool_percent`: max % of memory the compressed pool may occupy.
- `accept_threshold_percent`: hysteresis; once the pool hit the limit, zswap refuses new pages until it drops below this % of the max (avoids thrash flipping pages in and out). 100 disables hysteresis. Kernel doc example uses 80.
- Compressor: default from `CONFIG_ZSWAP_COMPRESSOR_DEFAULT`; override with `zswap.compressor=` or sysfs. Changing at runtime does not recompress existing pages; they stay in the old pool and use their original compressor until freed.
- Same-filled pages: checked before compression; stored as pattern/value with compressed length 0 (no pool memory).
- zpool allocators: kernel doc says zswap uses zsmalloc. Article: "z3fold and zbud (along with the zpool interface itself) have been removed from the upstream kernel, so on a current kernel you don't need to set this." On distro kernels that still have them, prefer zsmalloc (better ratio; zbud/z3fold use fixed-size objects and waste space). Verified on Linux 6.18.66 (`mm/zswap.c`): the only module parameters are `enabled`, `compressor`, `max_pool_percent`, `accept_threshold_percent`, `shrinker_enabled`; there is no `zpool` parameter and no `CONFIG_ZPOOL`/`CONFIG_ZSWAP_ZPOOL_DEFAULT_*` in the NixOS kernel config. `zswap.zpool=` on the cmdline is dead weight there.
- Enabling: `CONFIG_ZSWAP_DEFAULT_ON` decides boot default; `zswap.enabled=0/1` overrides; runtime toggle at `/sys/module/zswap/parameters/enabled`. Disabling at runtime stops new stores but does not flush the pool; `swapoff` faults everything back in.
- Per-cgroup: `/sys/fs/cgroup/<cg>/memory.zswap.writeback` (0 disables writeback to disk).
- Stats: debugfs `/sys/kernel/debug/zswap/` (pool size, stored pages, same-filled, reject reasons).

### zram
- RAM-backed compressed block device `/dev/zramN`; swap on it goes through the block layer like any disk (`zram_submit_bio()`). Setup: `modprobe zram`; write `comp_algorithm`, then `disksize`; `mkswap`; `swapon -p <prio>`.
- `disksize`: virtual capacity, thin-provisioned (~0.1% of disksize used when idle). Kernel doc: no point exceeding 2x RAM (expects 2:1 ratio).
- `comp_algorithm`: must be set before `disksize`; cannot change once initialized. `algorithm_params` for level/dict (replaced per write; set algorithm first).
- `mem_limit`: optional cap on actual RAM used for compressed data (0 disables).
- Priority: swap device with highest priority is used first; when full the kernel falls to lower-priority devices.
- LRU inversion (article): with zram at top priority and disk swap below, the first pages swapped out (usually cold init data) fill zram permanently; later (hotter) pages spill to disk. Fast tier is clogged with the coldest data; gets worse with uptime; you also pay compress/decompress on pages you do not use. Worse than no compressed swap. Priority does not make zram a tier.
- Writeback (`CONFIG_ZRAM_WRITEBACK`, since 4.14): `backing_dev` must be a dedicated unformatted block device/partition (not an existing swap partition or file; kernel doc says partitions only), set *before* `disksize`. Nothing happens automatically: you must trigger it, e.g. `echo huge > writeback`, `echo incompressible > writeback`, or `echo 3600 > idle; echo idle > writeback` (needs `CONFIG_ZRAM_TRACK_ENTRY_ACTIME` for time-based idle). One-shot snapshots, not tied to reclaim/pressure; you must pick magic age thresholds with a timer/cron. Also `writeback_limit(_enable)` for flash wear budgeting, `compressed_writeback`, `writeback_batch_size` (default 32). From Linux 6.16 the writeback interface takes `key=value` (`type=`, `page_index=`, `page_indexes=LOW-HIGH`). Article verdict: "a workaround, not a solution".
- Recompression (`CONFIG_ZRAM_MULTI_COMP`): up to 3 secondary algorithms via `recomp_algorithm` (priority 1..3); trigger with `recompress` (`type=idle|huge|huge_idle priority=N threshold=bytes max_pages=N`). Also manually triggered.
- Stats: `mm_stat`, `bd_stat`, `io_stat`, `zramctl`.

### Why not both
- If zram is the swap device, zswap never sees the pages in a useful way: **[INFERENCE]** zswap stores in front of whichever swap device is chosen, so pages bound for zram get compressed twice (zswap pool, then zram), wasting CPU and RAM, and zram still has no eviction. The article does not discuss combining them directly; its position is that they are alternatives (zswap = tiering in front of disk; zram = standalone device).
- Article-stated problems that apply to any zram+disk combo: LRU inversion, no eviction from zram, thin-provisioned slot accounting hides OOM.
- Practical rule: pick one. If zram is chosen, set `zswap.enabled=0` explicitly; if zswap is chosen, no zram swap.

## 3. Concrete tunables

### zswap kernel cmdline / sysfs (`/sys/module/zswap/parameters/`)
| Cmdline | Sysfs file | Notes |
|---|---|---|
| `zswap.enabled=1` | `enabled` | Overrides `CONFIG_ZSWAP_DEFAULT_ON`. |
| `zswap.compressor=zstd` | `compressor` | Must be built-in or loadable in early boot (see checklist). Runtime change leaves old pool intact. |
| `zswap.max_pool_percent=20` | `max_pool_percent` | Value is an example; kernel default not read here. Repo's bootstrap uses 50 on a 1 GB host. |
| `zswap.accept_threshold_percent=90` | `accept_threshold_percent` | Example value; 100 disables hysteresis. |
| `zswap.shrinker_enabled=1` | `shrinker_enabled` | Default off unless `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON`. Enables the dynamic shrinker the article relies on. Requires kernel with that feature (>=6.8 **[INFERENCE]**). |
| `zswap.zpool=zsmalloc` | `zpool` | Only on kernels still having zpool; removed upstream per article. |
| (cgroup) | `/sys/fs/cgroup/<cg>/memory.zswap.writeback` | 0 = never write to disk. 6.8+. |

Check: `cat /sys/module/zswap/parameters/enabled`; `grep -r . /sys/kernel/debug/zswap/` (root).

### zram sysfs (`/sys/block/zram0/`)
`comp_algorithm`, `disksize`, `mem_limit`, `backing_dev`, `idle`, `writeback`, `recomp_algorithm`, `recompress`, `writeback_limit`, `mm_stat`, `bd_stat`. Order: algorithm params and `backing_dev` before `disksize`.

### vm sysctls
- `vm.page-cluster`: kernel default 3 (8-page readahead). Article: harmful for zram because there is no locality; recommended value for zram is therefore 0 (article implies this; it gives no number). **[INFERENCE]** For zswap-in-front-of-disk, the default is likely acceptable for pages that reach disk; zswap hits are decompressed per page, so 0 is also reasonable for compressed-RAM-heavy hosts. Not stated by the article.
- `vm.swappiness`: the article does not give a recommended value. **[INFERENCE]** Values above the default 60 (e.g. 100-180, allowed in kernels >= 5.8) are commonly recommended for compressed swap because swapping is cheaper than file cache reread; for zswap with disk swap the default is a reasonable start. Verify per workload; not sourced.

## 4. NixOS mapping

### zram: `zramSwap.*` (nixpkgs `nixos/modules/config/zram.nix`, implemented via `services.zram-generator`)
| Option | Default | Meaning |
|---|---|---|
| `zramSwap.enable` | false | Enable zram swap. |
| `zramSwap.algorithm` | `"zstd"` | `compression-algorithm`; enum `842 lzo lzo-rle lz4 lz4hc zstd` or any string. Check `/sys/class/block/zram*/comp_algorithm`. |
| `zramSwap.memoryPercent` | 50 | `zram-size = N/100 * ram`. Max amount *storable* (uncompressed), not RAM used. |
| `zramSwap.memoryMax` | null | Bytes; if set, `min(size, memoryMax/1024/1024)`. |
| `zramSwap.priority` | 5 | `swap-priority`. Doc says "should be higher than your disk-based swap devices". Warning: per the article this is exactly the LRU-inversion configuration if disk swap exists. |
| `zramSwap.writebackDevice` | null | `writeback-device` (dedicated block device, e.g. `/dev/zvol/...`). Generator only attaches it; it does not schedule flushes (**[INFERENCE]**: zram-generator sets `backing_dev` only; no periodic writeback is generated by this module; the article says you must run your own timer). |
| `zramSwap.swapDevices` | 1 | Number of zram devices; assertion forbids `writebackDevice` with more than 1. |

`zramSwap.numDevices` is removed.

### zswap: `boot.zswap.*` (nixpkgs `nixos/modules/system/boot/zswap.nix`, present in the pin of this repo)
| Option | Default | Meaning |
|---|---|---|
| `boot.zswap.enable` | false | Enable zswap. |
| `boot.zswap.compressor` | `"zstd"` | `zswap.compressor=`. |
| `boot.zswap.zpool` | `zsmalloc` (kernel >= 6.3) | Only emitted for kernels < 6.18 (zpool removed). |
| `boot.zswap.maxPoolPercent` | 25 | `zswap.max_pool_percent=`. |
| `boot.zswap.acceptThresholdPercent` | 90 | `zswap.accept_threshold_percent=`. |
| `boot.zswap.shrinkerEnabled` | true | `zswap.shrinker_enabled=1`, the dynamic shrinker the article relies on. |
| `boot.zswap.dynamicSwap` | `services.swapspace.enable` | Skips the backing-swap assertion when swap is added at runtime. |

The module sets the kernel parameters, the same values through `boot.kernel.sysfs.module.zswap.parameters` (applied on switch), and adds the compressor and zpool to `boot.initrd.kernelModules`. It asserts `!zramSwap.enable` (double compression) and `swapDevices != [ ]` (zswap needs a backing store). Hand-written `zswap.*` kernel parameters bypass both assertions; prefer the module.

On the NixOS 6.18 kernel `CONFIG_ZSWAP=y`, `CONFIG_ZSWAP_DEFAULT_ON` and `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON` are unset, the default compressor is zstd, `CONFIG_ZSMALLOC=y`, `CONFIG_CRYPTO_ZSTD=y`, `CONFIG_ZRAM=m`.
- If the kernel has `CONFIG_ZSWAP_DEFAULT_ON`, you only need to set the tunables; to force off use `zswap.enabled=0`.
- Hibernation: article says zswap handles it transparently.

### Encrypted swap considerations
- **[INFERENCE]** NixOS offers `swapDevices.*.randomEncryption` (per-boot random key via dm-crypt) and `swapDevices.*.priority`. Verify against <https://search.nixos.org/options?query=swapDevices>. Random-encrypted swap cannot be used for hibernation.
- zswap writeback to an encrypted swap device: pages evicted from the pool go through dm-crypt, so you pay compression (RAM) + encryption (CPU) only for cold data that reaches disk; hot data stays in the pool unencrypted in RAM (same as any RAM). **[INFERENCE]**
- The article: encrypted swap is the alternative to Fedora's diskless zram for keeping secrets off disk, but "adds configuration complexity and still requires trusting the key management story". If the requirement is "never persist secrets", zram-only + userspace OOM (the Fedora model) satisfies it with the least surface; zswap + random-encrypted swap is the other option; zswap with `memory.zswap.writeback=0` per cgroup prevents disk writes for specific services.
- zram writeback to a disk device writes plaintext unless the backing device is encrypted. **[INFERENCE]** (zram writes raw or compressed pages; no encryption layer of its own is mentioned in the docs.)

### Repo state (validated 2026-12-10, kernel 6.18.66)
- bootstrap (live image, diskless): had `zswap.enabled=1 max_pool_percent=50 compressor=zstd zpool=zsmalloc` next to `zramSwap.enable`, so zswap sat in front of zram, and `zswap.zpool` does not exist on 6.18. Now zram only, `zswap.enabled=0`, `vm.page-cluster=0`.
- nous (tmpfs root): zram only, kernel default zswap off. Reason (confirmed by the user): nous must not write (much) to persistent storage, so no disk swap is allowed. That removes zswap's backing store (zswap needs one) and makes zram the only option; this is the article's "private data / disk-free by design" case. Made `zswap.enabled=0` explicit, `vm.page-cluster=0`. Already in `modules/personality/nous/default.nix`: journald `Storage = "volatile"` (journal in `/run`), `Coredump.Storage = "none"`, capped tmpfs for `/tmp` (`boot.tmp.tmpfsSize = "25%"`) and root tmpfs `size=50%`.
- builder (16 GiB) and devlin (8 GiB), unencrypted Hyper-V guests: had zram and no disk swap. Now `boot.zswap.enable` in front of an unencrypted 4G swap partition (disko, `discardPolicy = "both"`). zswap takes one swap slot per stored page, so 4G also caps the uncompressed amount zswap holds; grow the partition before raising `maxPoolPercent`.
- systemd-oomd: before 2026-12-10 only nous watched slices (`modules/oomd.nix`, now deleted). Every host now runs the shared `modules/oom.nix` (pressure rule on system/user slices, swap rule on `-.slice`); toot and poot add `modules/personality/oci-micro.nix`; beta gained zram. See `reference/oom-killers.md`. Sections 4a/4b below predate this and still mention `oomd.nix`.
- OCI hosts (`modules/personality/oci.nix`, 1 GB, encrypted disks): zram only; toot and poot follow section 4b through `oci-micro.nix` (zram 100%, SwapUsedLimit 70%, MGLRU `min_ttl_ms` 1000, nix-daemon caps). gale (RAM unknown) gets only the shared module.

## 4a. Swap tunables for NVMe and virtual storage

Context: every host is on NVMe-backed storage (Hyper-V VHDX on NVMe for bootstrap/nous/builder/devlin; OCI paravirtual block volumes for the oci hosts) and none of them suspends or hibernates. Two target layouts:

- **(a)** zswap in front of an NVMe swap partition (builder, devlin).
- **(b)** zram only, no disk swap (bootstrap, nous, oci).

Sources: kernel `vm.rst` <https://docs.kernel.org/admin-guide/sysctl/vm.html>, MGLRU <https://docs.kernel.org/admin-guide/mm/multigen_lru.html>, THP <https://docs.kernel.org/admin-guide/mm/transhuge.html>, cgroup v2 <https://docs.kernel.org/admin-guide/cgroup-v2.html>, zswap <https://docs.kernel.org/admin-guide/mm/zswap.html>, `systemd.resource-control(5)` <https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html>, `oomd.conf(5)` <https://www.freedesktop.org/software/systemd/man/latest/oomd.conf.html>, block scheduler doc <https://docs.kernel.org/block/switching-sched.html>, nixpkgs pin `/nix/store/g1gky855q4lja7acc3palc1ajhhw24rh-source`, disko `lib/types/swap.nix` at the repo's pinned rev <https://raw.githubusercontent.com/nix-community/disko/4c5311618475463ea759d4a6f8db95e135e665e4/lib/types/swap.nix>.

"Kernel default" below is the documented default; where I also read a live value it is labelled "observed on the workstation this doc was written on" (Linux 6.18.66, `/proc/sys/vm`, `/sys/kernel/mm`), which is a NixOS-like host but not one of the targets. "Recommended" values are mostly **[INFERENCE]**: the kernel docs say the optimum is workload-dependent ("An optimal value will require experimentation") and Chris Down's article gives no numbers for any of these. Treat them as starting points to measure against (`vmstat 1`, `/proc/pressure/memory`, `zramctl`, `/sys/kernel/debug/zswap/`).

NixOS spelling used throughout: `boot.kernel.sysctl."vm.x" = v;` (sysctl.nix in the pin), `boot.kernelParams = [ ... ];`, `boot.kernel.sysfs.<path-as-attrs> = v;` (the pin's `zswap.nix` uses `boot.kernel.sysfs.module.zswap.parameters`, so the same option writes under `/sys`), `swapDevices = [ { ... } ]`, and disko `content = { type = "swap"; ... }`.

### 4a.1 vm sysctls

| Tunable | What it does (source) | Default | (a) zswap + NVMe swap | (b) zram only | NixOS |
|---|---|---|---|---|---|
| `vm.swappiness` | Rough relative IO cost of swap vs filesystem paging, range 0-200. 100 = equal cost, page cache and swap-backed pages get equal pressure; below 100 swap is treated as more expensive; above 100 cheaper. 0 = no swap until free + file pages fall below the high watermark in a zone. Doc: for zram/zswap and for hybrid setups with swap on a faster device than the filesystem "values beyond 100 can be considered"; if random IO to swap is on average 2x faster than filesystem IO, use 133 (x + 2x = 200). Also notes filesystem IO under pressure is usually more efficient than swap's random IO. | 60 (doc; observed 60) | **100**, up to ~133 if zswap hits dominate. Rationale **[INFERENCE]**: swap and the root filesystem sit on the same NVMe, so a disk-IO ratio of ~1:1 is the neutral setting, and a zswap hit is cheaper than a page-cache re-read, so lean slightly above 100 only after measuring. | **150** as a starting point (range 133-180) **[INFERENCE]**: in-memory swap is far cheaper than re-reading files; the doc only says "beyond 100 can be considered". Pair with systemd-oomd. | `boot.kernel.sysctl."vm.swappiness" = 100;` |
| `vm.page-cluster` | Log2 of the swap readahead window: pages swapped out together are read back together on a fault. 0 = 1 page, 3 = 8 pages. 0 disables swap readahead. "Lower values mean lower latencies for initial faults, but ... extra faults and I/O delays for following faults." | 3 (8 pages; doc; observed 3) | **0** **[INFERENCE]**. NVMe has no seek penalty; zswap hits are decompressed per page, so speculative neighbours burn CPU and swap-cache space. The article notes sequential still beats random on NAND, so **1** (2 pages) is the conservative alternative; decide by `pswpin` vs fault latency. | **0**. Article: zram pages have no locality, so reading 7 neighbours pollutes the swap cache; the repo already sets this on bootstrap and nous. | `boot.kernel.sysctl."vm.page-cluster" = 0;` |
| `vm.vfs_cache_pressure` | Tendency to reclaim dentry/inode caches relative to page cache and swap cache. 100 = "fair"; below 100 retains more, 0 never reclaims (can OOM); well above 100 costs reclaim lock time. Must be used with `vfs_cache_pressure_denom`. | 100 (doc; observed 100) | Leave at 100. Not swap-specific; lowering it makes the kernel prefer swapping anon pages over dropping inode caches **[INFERENCE]**, which is wrong for builders where file metadata is cold. | Leave at 100. | `boot.kernel.sysctl."vm.vfs_cache_pressure"` (only if measured) |
| `vm.watermark_scale_factor` | Distance between zone watermarks in units of 1/10000 of node memory: how much free memory kswapd keeps and when it wakes. Max 3000. Doc: high allocstall or `kswapd_low_wmark_hit_quickly` means kswapd keeps too little free for the allocation bursts. | 10 = 0.1% (doc; observed 10) | Leave at 10 unless `/proc/vmstat` `allocstall_*` climbs; then **30-100** **[INFERENCE]** (0.3-1% of RAM kept free, ~25-80 MiB on 8 GiB). Raising it makes background reclaim, and so swap-out, start earlier; with a compressed pool in front that is cheap. | Same; with zram, early reclaim costs CPU only. Same trigger and range **[INFERENCE]**. | `boot.kernel.sysctl."vm.watermark_scale_factor" = 50;` |
| `vm.watermark_boost_factor` | Temporarily raises reclaim target after fragmentation events (pageblock mixing), as a fraction of the high watermark, units 1/10000: 15000 = up to 150%. 0 disables. Intent: help future high-order allocations (THP, hugetlb). | 15000 (doc; observed 15000) | Leave. Setting 0 stops fragmentation-triggered reclaim, which can show up as unexplained swap-out on hosts with spare RAM **[INFERENCE]**; try 0 only if `pgscan_kswapd` rises while memory is free. | Same. | `boot.kernel.sysctl."vm.watermark_boost_factor" = 0;` (only if measured) |
| `vm.min_free_kbytes` | Reserve for PF_MEMALLOC allocations; sets the min watermark per zone. Kernel computes it from lowmem and may raise it itself for THP; once written it is no longer adjusted. Below 1024 KiB the system "will become subtly broken"; too high OOMs instantly. | auto (observed 67584 KiB on a 6.18 host; scales with RAM) | Leave auto. Swap-to-NVMe and zswap writeback need memory to make progress, so never lower it. | Leave auto. zram compression buffers also need atomic headroom **[INFERENCE]**. | Do not set. |
| `vm.dirty_ratio` / `vm.dirty_background_ratio` / `vm.dirty_bytes` / `vm.dirty_background_bytes` | Writeback thresholds as % of *available* memory (free + reclaimable, not total RAM): background flusher starts at `dirty_background_*`; writers block and write themselves at `dirty_*`. The `_bytes` forms override the ratio forms (one or the other reads as 0). `dirty_expire_centisecs` (age at which dirty data is flushed) and `dirty_writeback_centisecs` (flusher interval) also exist. | ratio 20 / bg 10, expire 3000, interval 500 (observed; the doc excerpt gives no numbers) | Set absolute caps so a large flush cannot queue ahead of swap IO on the shared virtual disk: `dirty_background_bytes` 256 MiB, `dirty_bytes` 1 GiB (8 GiB host) / 2 GiB (16 GiB host) **[INFERENCE]**. Default 20% of 16 GiB is ~3 GiB of dirty data that must drain through the same VHDX. | Same values: there is no swap IO on disk, but nix builds and image writes still drain through the same disk and a dirty-heavy page cache forces reclaim that pushes anon pages into zram. **[INFERENCE]** | `boot.kernel.sysctl."vm.dirty_background_bytes" = 268435456; "vm.dirty_bytes" = 1073741824;` |
| `vm.overcommit_memory` | 0 heuristic: refuses obvious overcommits by comparing the request to **total memory plus swap**; 1 always allow; 2 never overcommit. | 0 (doc) | Keep 0. | Keep 0. Never use 2 with zram: the zram `disksize` counts as swap in the commit limit, yet its real RAM cost is the compressed size, so mode 2 accounting is meaningless here **[INFERENCE]**. Also note the heuristic limit grows with the zram size. | `boot.kernel.sysctl."vm.overcommit_memory" = 0;` (default) |

### 4a.2 THP, MGLRU, discard, scheduler, priority

| Topic | Detail | (a) zswap + NVMe swap | (b) zram only | NixOS |
|---|---|---|---|---|
| **THP / mTHP and swap** | Kernel doc counters: `thp_swpout` = huge page swapped out in one piece; `thp_swpout_fallback` = split before swapout (usually failed to allocate contiguous swap); per-size mTHP stats under `/sys/kernel/mm/transparent_hugepage/hugepages-<size>/stats/` include `zswpout` (huge page stored to zswap in one piece), `swpout`, `swpin`, `*_fallback`. Article's quoted 6.19 `zswap_store()` loops over every page of the folio, i.e. large folios are stored in zswap, not forced to split. `max_ptes_swap` (khugepaged) bounds how many swapped pages may be pulled in when collapsing, "a higher value can cause excessive swap IO". Observed on the workstation: `enabled=madvise`, mTHP size dirs present with 64kB `enabled` = `never`. | Leave THP `madvise` (the observed default) and per-size mTHP off unless a workload asks for them **[INFERENCE]**: it avoids large-folio fragmentation of swap clusters and unpredictable split fallbacks; watch `thp_swpout_fallback`. Keep `khugepaged/max_ptes_swap` at its default. | Same. I did not verify whether zram swap handles large folios without splitting **[INFERENCE: unverified]**. | `boot.kernel.sysfs.kernel.mm.transparent_hugepage.enabled = "madvise";` only if the kernel default differs |
| **MGLRU** (`/sys/kernel/mm/lru_gen/`) | `enabled`: 0x0001 main switch; 0x0002/0x0004 page-table accessed-bit clearing; `y` enables all (default follows `CONFIG_LRU_GEN_ENABLED`). `min_ttl_ms`: protect the working set of the last N ms from eviction; if it cannot be kept, **the kernel OOM killer fires**; doc says N=1000 removes janks and 3000 makes them less noticeable at the risk of premature OOM kills; designed for users "who do not have `oomd`". Default 0 (doc). Observed on the workstation: `enabled=0x0007`, but `min_ttl_ms=1000` (not the doc default, so someone set it there). | Leave `enabled` at `y`. Keep **`min_ttl_ms = 0`** where systemd-oomd runs (it kills by PSI policy and cgroup, whereas `min_ttl_ms` kills by the imprecise kernel OOM killer, see article); builder and devlin do not import oomd today (section 4 "Repo state"), so import it there too or this becomes a gap. | Same, and more so: with zram the thrash cost is CPU, not IO, and the article warns about the kernel OOM killer lagging behind. Exception: the 1 GiB OCI hosts, section 4b. | `boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 0;` (explicit, since another host sets 1000) |
| **Swap discard** | `swapon --discard=once` discards the whole swap area at swapon; `pages` discards freed swap clusters asynchronously before reuse; `both` does both (text from nixpkgs `swapDevices.*.discardPolicy` and disko's swap type, which passes `--discard[=once|pages]`). `fstrim` operates on mounted filesystems **[INFERENCE]**, so it never trims a swap partition; `pages` is the only continuous option. zram: freed swap slots are signalled to zram ("notify_free" in `io_stat`, kernel zram doc), so no discard flag is needed. | `discardPolicy = "both"` as the repo does (disko) is reasonable for a dynamic VHDX: `once` clears stale data at boot, `pages` returns freed blocks. Cost on NVMe-backed storage is small **[INFERENCE]**; whether Hyper-V actually shrinks the VHDX depends on host-side `Optimize-VHD` **[INFERENCE]**. On OCI volumes use `once` or none unless the volume type supports UNMAP **[INFERENCE]**. With `randomEncryption`, disko passes `allowDiscards` whenever `discardPolicy != null`, which leaks which blocks are free. | N/A (no disk swap). | `swapDevices = [ { device = "..."; discardPolicy = "both"; } ];` or disko `content = { type = "swap"; discardPolicy = "both"; };` |
| **Swap priority** | Higher priority is used first; `null` lets the kernel choose a negative value (nixpkgs/disko text: "Priority is a value between 0 and 32767"). | Single disk swap: priority irrelevant; leave `null`. If a second swap device ever appears, the faster tier must have the higher priority; never put zram above disk (LRU inversion, section 2). | One zram device: irrelevant; `zramSwap.priority` default 5 is fine. | `swapDevices.*.priority`, disko `priority`, `zramSwap.priority` |
| **I/O scheduler** | Doc lists `mq-deadline`, `none`, `bfq`, `kyber`; set per device via `/sys/block/<dev>/queue/scheduler`. The workstation kernel config has deadline and kyber built in and bfq as a module. | `none` for NVMe and virtual disks **[INFERENCE]**: the Hyper-V host and the NVMe controller already schedule, and a guest-side scheduler adds latency to swap-ins. Hyper-V guests expose SCSI disks (`sd*`, storvsc), which may default to `mq-deadline` **[INFERENCE: check `cat /sys/block/sda/queue/scheduler`]**; OCI paravirtualised volumes show up as `sd*`/`nvme*` depending on attachment type **[INFERENCE]**. | zram block devices: no scheduler concern **[INFERENCE]**. Applies only to the disk holding the filesystems. | `services.udev.extraRules = ''ACTION=="add\|change", KERNEL=="sd[a-z]\|nvme[0-9]n[0-9]", ATTR{queue/scheduler}="none"'';` |
| **Per-cgroup zswap** | `memory.zswap.max` (default `max`): hard limit on a cgroup's zswap pool; at the limit it refuses new stores until entries fault in or go to disk. `memory.zswap.writeback` (default 1, hierarchical): 0 disables all swapping to devices, both zswap writeback and swap after store failure; unlike `memory.swap.max=0` it still allows storing in the pool; recurring store failures (incompressible) cause reclaim inefficiency; no effect if zswap is off. `memory.zswap.current` shows usage. systemd: `MemoryZSwapMax=` (since v253) sets `memory.zswap.max`; `MemoryZSwapWriteback=` (since v256) sets writeback, default true unless `DefaultMemoryZSwapWriteback=` in `systemd-system.conf`. The nixpkgs pin sets `MemorySwapMax = 0; MemoryZSwapMax = 0;` together for openbao, ntpd-rs, glpi-agent (secrets / timing-sensitive daemons): `MemoryZSwapMax=0` alone would just push that cgroup's pages to disk swap, so set both to keep it fully off swap. | Use `MemoryZSwapWriteback = false` for latency-critical services that should stay RAM-only but still benefit from compression; use `MemorySwapMax = 0` + `MemoryZSwapMax = 0` for secret-bearing services. Leave builds/nix-daemon at defaults. | No effect: with zram there is no zswap pool. Use `MemorySwapMax = 0` to keep a service off zram (the only per-cgroup control for zram swap use; zram memory itself is not cgroup-charged, article). | `systemd.services.<n>.serviceConfig = { MemoryZSwapWriteback = false; };` and `systemd.settings.Manager.DefaultMemoryZSwapWriteback` (**[INFERENCE]** option path) |
| **systemd-oomd** | `SwapUsedLimit=` (oomd.conf, default 90%): acts only when both the memory-used fraction **and** swap-used fraction exceed it, on eligible cgroups with swap use above 5% of total swap, highest first; which cgroups: `ManagedOOMSwap=kill` on the unit. `DefaultMemoryPressureLimit=` (default 60%) over `DefaultMemoryPressureDurationSec=` (default 30s) for PSI-based kills via `ManagedOOMMemoryPressure=kill`. The nixpkgs oomd module sets `ManagedOOMMemoryPressure=kill` with a 80% limit (mkDefault) on the root, system and user slices when `enableRootSlice`/`enableSystemSlice`/`enableUserSlices` are set, and does not set `ManagedOOMSwap`. The repo's `modules/oomd.nix` (marked ARCHIVED in its header; imported only by nous) sets 60% / 20s and enables root, system and user slices. | Swap-used percentage is of the 4-8 GiB partition, and zswap-resident pages hold swap slots too **[INFERENCE]**, so 90% means the partition is nearly full: late but safe. Keep PSI-based killing as the primary mechanism; add `ManagedOOMSwap=kill` to `system.slice`/`user.slice` only if you want a swap-full backstop. builder and devlin need `modules/oomd.nix` (or equivalent) imported first. | Swap size = zram `disksize` (default 50% of RAM), thin-provisioned, so "90% used" is relative to a virtual size, not RAM (Cloudflare brownout in the article is this mismatch). Rely on PSI (`DefaultMemoryPressureLimit`) and consider `SwapUsedLimit = "70%"` **[INFERENCE]** on zram-only hosts. systemd-oomd is mandatory here (article). | `systemd.oomd.enable = true; systemd.oomd.settings.OOM.SwapUsedLimit = "70%";` |

### 4a.3 No hibernation: what to drop, and how to size swap

Nothing suspends or hibernates, so nothing needs swap to hold a RAM image:

- **No `resume=` / `boot.resumeDevice`.** NixOS adds `resume=` to the initrd only when `boot.resumeDevice != ""` (`system/boot/systemd/initrd.nix`, `stage-1.nix` in the pin). Leave it empty; in disko leave `resumeDevice = false` (default).
- **`nohibernate` kernel parameter**: optional hardening. The pin adds it via `security.protectKernelImage` and via `zfs.nix` unless `boot.zfs.unsafeAllowHibernation`; otherwise set `boot.kernelParams = [ "nohibernate" ];` yourself (verified in `security/misc.nix`). It prevents a resume image being written to swap even if someone triggers it.
- **Swap need not be >= RAM.** The ">= RAM" rule exists only to fit the hibernation image **[INFERENCE: common knowledge, not in the sources read]**. The article says nothing on size beyond disk swap being worthwhile; size for the cold anonymous working set plus headroom.
- **Random-encrypted swap becomes possible** (it cannot be a resume device); not needed on unencrypted Hyper-V guests.
- Optionally disable the units: `systemd.targets.hibernate.enable = false;` (and `hybrid-sleep`, `suspend`, `sleep`) **[INFERENCE: option names]**; pointless on headless guests.

**Sizing guidance** **[INFERENCE]** (the article and docs give no sizes; derived from the mechanics below):

- zswap maps each stored page to a swap entry (kernel zswap doc: "mapping of the swap entry ... to the zsmalloc handle"). So **the swap partition size caps the uncompressed amount that zswap plus disk can hold together**, even when the compressed pool is small. A 4 GiB partition cannot hold more than 4 GiB of swapped-out data in total.
- The pool uses compressed bytes: `boot.zswap.maxPoolPercent` (module default 25) of RAM is the cap on compressed memory; at the article's example ratios (3:1 to 5:1) a 25% pool can hold far more than 25% of RAM in pages.

| Host | (a) zswap + NVMe partition | (b) zram-only |
|---|---|---|
| **8 GiB** (devlin, nous) | Swap partition **4 GiB** (range 4-8; the repo's 8 GiB is fine and cheap on a dynamic VHDX). `boot.zswap.maxPoolPercent = 25` (module default) = up to 2 GiB of compressed pool; keep `acceptThresholdPercent = 90`, `shrinkerEnabled = true` (module defaults). | `zramSwap.memoryPercent = 50` (4 GiB virtual; at 3:1 about 1.4 GiB of RAM when full) up to 100% (8 GiB, Fedora style, cap 8 GiB, needs oomd). Kernel doc: more than 2x RAM is pointless; ~0.1% of `disksize` is used when idle. |
| **16 GiB** (builder) | Swap partition **8 GiB** (range 6-12) for large nix builds. `maxPoolPercent` 25 = 4 GiB compressed pool; can be lowered to 15-20 to leave RAM to the builders **[INFERENCE]**. | `memoryPercent = 50` (8 GiB) or `memoryMax = 8 * 1024 * 1024 * 1024` for a hard 8 GiB virtual cap; more adds nothing. |
| **1 GiB** (oci) | N/A (no disk swap, encrypted volumes) | `memoryPercent = 100` is reasonable here (Fedora logic: 1 GiB virtual, 3:1 compression is ~340 MiB) **[INFERENCE]**; keep oomd and `vm.page-cluster = 0`. |

Starting `boot.kernel.sysctl` for each class (**[INFERENCE]** values, see the table for rationale):

```nix
# (a) zswap + NVMe swap partition (builder, devlin)
boot.kernel.sysctl = {
  "vm.swappiness" = 100;
  "vm.page-cluster" = 0;
  "vm.dirty_background_bytes" = 268435456; # 256 MiB
  "vm.dirty_bytes" = 1073741824;           # 1 GiB (2 GiB on 16 GiB hosts)
};
boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 0;

# (b) zram only (bootstrap, nous, oci)
boot.kernel.sysctl = {
  "vm.swappiness" = 150;
  "vm.page-cluster" = 0; # already set in the repo
  "vm.dirty_background_bytes" = 268435456;
  "vm.dirty_bytes" = 1073741824;
};
boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 0;
systemd.oomd.settings.OOM.SwapUsedLimit = "70%";
```

### 4a.4 nous: no persistent writes allowed

Constraint: nothing may be swapped or written out to the VHDX beyond what is deliberately persisted under `/persistent` and the Nix store. Consequences **[INFERENCE]** unless cited:

- **Swap**: zram only, never a disk swap partition/file, and never `zramSwap.writebackDevice` (it writes pages to the backing device; the article describes it as manual and plaintext on disk). Keep `zswap.enabled=0` (zswap with no swap device has nothing to write back to, and stays inert but would double-compress in front of zram). Do not enable `boot.zswap.*` here: the module asserts `!zramSwap.enable`.
- **tmpfs is swap-backed**: pages in the root and `/tmp` tmpfs (RAM files) are shmem and can be swapped out, here into zram. So tmpfs contents compete with anonymous memory for the same RAM, and the zram device holds both. The size caps (`size=50%` root, `/tmp` 25%) are limits on that, not reservations; every byte in tmpfs is RAM that processes cannot use (as the repo comment says). Keep the caps.
- **Dirty writeback**: the only disk writes are to `/persistent` and the Nix store. Make them rare and batched rather than constant: higher `vm.dirty_expire_centisecs` (e.g. 6000-12000, default 3000 observed) and `vm.dirty_writeback_centisecs` (e.g. 1500-3000, default 500 observed) mean fewer, larger flushes; this trades durability of un-synced data for fewer writes, so only on data that can be lost or that applications `fsync` themselves. Keep `vm.dirty_bytes` / `vm.dirty_background_bytes` caps (256 MiB / 1 GiB) so a burst cannot make writers stall. Setting `vm.dirty_writeback_centisecs = 0` disables periodic writeback entirely (kernel doc) and is not recommended: dirty data would then only flush on thresholds or `sync`. The kernel docs do not give numbers; these are starting points.
- **No new persistent writers**: journald `volatile` and `Coredump.Storage = "none"` are already set; keep them, because a persistent journal or core dumps would be the first source of disk writes. Do not set `Storage = "persistent"` or add `systemd-pstore`/`/var/log` mounts without the user's approval **[INFERENCE: assumed to follow from the constraint]**.
- **swappiness**: with zram-only on nous, **150** (section 4a.1) is acceptable because swapping costs CPU only, not disk writes; it also reduces page-cache pressure that would otherwise cause re-reads of the Nix store from disk (reads are fine, writes are the constraint; the article notes zram-only shifts pressure onto the page cache, which means re-reads, and dirty writeback if the cache is dirty).
- **Sizing (8 GiB host)**: `zramSwap.memoryPercent = 50` (default) leaves 4 GiB virtual swap; with tmpfs also drawing on RAM, do not raise above 100% (kernel doc: >2x RAM pointless). Pair with systemd-oomd (already enabled) since a full zram has no disk fallback (article: hard limit; OOM-or-hang without a userspace killer). `SwapUsedLimit = "70%"` is the suggested earlier trigger.
- **MGLRU**: keep `min_ttl_ms = 0` (explicit), since kernel-OOM kills under thrash are worse than oomd kills on a host with no disk fallback.
- **No discard / scheduler concerns for swap**: there is no disk swap, so `discardPolicy` and the `swapDevices` entries do not apply. The I/O scheduler setting (`none`) only affects the persistent filesystem.

## 4b. OCI x86_64 hosts with 1 GiB RAM (toot, poot)

Read for this section: `modules/personality/oci.nix`, `toot/` and `poot/` (`default.nix` imports only `../oci.nix`, `facts.nix` has ssh, tang and initrd-ssh services), `modules/unlock/{default,luks,client,server}.nix`, `modules/personality/common.nix`, `modules/personality/bootstrap/default.nix`, `modules/oomd.nix`, `modules/health/default.nix` and `deploy/deploy.nu`.

Platform facts (Oracle docs, <https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm>): VM.Standard.E2.1.Micro is 1/8 of an OCPU "with the ability to use additional CPU resources" (burstable), 1 GB memory, up to 50 Mbps internet and 480 Mbps to private/same-region endpoints; minimum boot volume 47 GB. Block Volume doc (<https://docs.oracle.com/iaas/Content/Block/Concepts/blockvolumeperformance.htm>): the default Balanced level gives 60 IOPS/GB and 480 KBPS/GB (max 25,000 IOPS and 480 MB/s per volume). **Derived for a 47 GB boot volume** (assuming the default Balanced level, which the doc states is the default for boot volumes): about 2,820 IOPS and 22.5 MB/s, i.e. random 4 KiB swap IO tops out near 11 MiB/s, shared with every filesystem read and write of the root and `/nix` LUKS volumes. Shape-level IOPS caps for the Micro shape were not found in what I read **[INFERENCE]: they may be lower**.

### 4b.1 Where the memory goes

Numbers are estimates **[INFERENCE]** unless stated; verify with `/proc/meminfo`, `systemd-cgtop -m`, `smem` or `ps_mem`, and `zramctl` on a live host.

| Consumer | Rough size | Notes |
|---|---|---|
| Usable RAM | about 0.93-0.97 GiB | MemTotal is below 1 GiB after firmware/kernel reservations. |
| Kernel image, slab, page tables, `struct page` array (64 B per 4 KiB page, about 15 MiB) | 80-120 MiB | Not swappable. |
| crashkernel / kdump reservation | 0 | No `crashkernel` in `modules/` and no kdump option set; I did not find a NixOS default reservation **[INFERENCE]**. Never add one on this shape. |
| systemd, journald, udevd, networkd, resolved (with mDNS), logind, oomd (if enabled) | 40-70 MiB | resolved and networkd stay small. |
| sshd and a login session | 10-20 MiB | `allowSFTP = false`. |
| tangd | under 5 MiB per request | socket-activated (`services.tang` with `listenStream`); clevis in the initrd is shell + curl + jose. |
| nix-daemon, idle | 10-30 MiB | Grows with store DB size (47 GB disk, `/nix` is 30 GB+). |
| Steady state total (resident anon) | roughly 200-300 MiB | Leaves 600+ MiB for page cache and spikes. |
| Page cache (file-backed) | the rest | Needed for sshd/tangd/libc/systemd binaries and for the nix store DB (sqlite): evicting hot libraries means rereads from a 22 MB/s volume. |

**Is the initrd phase at risk? Probably not, but there is no swap there.** `zram-generator` runs in the booted system (`zramSwap` -> `services.zram-generator`), and the zram module is not in the initrd, so while the systemd initrd runs there is no compressed swap **[INFERENCE: nothing in `oci.nix` or `unlock/` adds zram to the initrd]**. What is in RAM during that phase: the compressed initrd the boot loader loaded, the unpacked initramfs (the initramfs root is memory-backed and is released after switch-root **[INFERENCE: standard kernel/systemd behaviour]**), the kernel, and processes: systemd, resolved, networkd, sshd, cryptsetup, clevis (bash + curl + jose). Transient peak is the compressed plus the unpacked initrd, probably 150-300 MiB **[INFERENCE]**. The repo already removed the one real initrd memory trap: `modules/unlock/luks.nix` formats with `--pbkdf pbkdf2` because argon2id "can use up to half the RAM of the machine that formats, too much for the 1 GB of an OCI VM.Standard.E2.1.Micro when the initrd opens the volume". Two LUKS volumes (`cryptroot`, `cryptnix`) are opened with pbkdf2, so no memory-hard KDF runs. Measure the initrd once: `nix path-info -S <toplevel>/initrd` and `zstdcat <initrd> | cpio -t --verbose | sort -k5 -n | tail` **[INFERENCE: initrd may be zstd or gzip, check with `file`]**; if it passes about 250 MiB unpacked, trim `boot.initrd` contents before touching swap.

What is *not* running on these hosts (checked by grep): `proesmans.health` is only enabled on builder and nous, `build-next` only on builder (`modules/personality/builder/default.nix`), so the nushell-based timers and hourly builds do not run on toot/poot. `oomd.nix` is not imported either (see below).

### 4b.2 zram vs zswap + swap here, and the recommendation

Options weighed:

1. **zram only** (current). One swap device, so no LRU inversion (article). Cost: a hard capacity, no tiering, not cgroup-charged (article). Failure mode: if non-swappable memory plus compressed pool exceeds RAM, the system either hangs in reclaim or the kernel OOM killer fires late (article). The Cloudflare brownout (<https://lore.kernel.org/r/20260303115358.1323188-1-matt@readmodwrite.com>) came from a huge thin-provisioned zram (377 GiB) whose free slots made `should_reclaim_retry()` spin; a zram sized at about 1x RAM shrinks the lie but does not remove it.
2. **zswap in front of a swap partition or swapfile on the encrypted disk.** Gains tiering, cgroup charging, and disk as a deep overflow (the article's default recommendation). On this shape: (a) disk swap IO is about 11 MiB/s of 4 KiB random IO at best, shared with the root and `/nix` volumes, so a thrash starves sshd, tangd and journald (derived above); (b) swap must be encrypted: either a LUKS swap volume (needs its own clevis binding and unlock, more initrd work) or `randomEncryption` (plain dm-crypt with a throwaway key at every boot, fine because nothing hibernates; the pin's `swapDevices.*.randomEncryption` forbids `/dev/disk/by-uuid` and `by-label` devices, and disko passes `allowDiscards` when `discardPolicy` is set); (c) swapfile on the encrypted ext4 root adds ext4 + dm-crypt allocation inside the reclaim path, a dedicated partition is simpler **[INFERENCE]**; (d) the disko layout is applied at install, so a new swap partition means a reinstall through `deploy.nu` (`root` is 16G, `nix` takes `100%`) **[INFERENCE]**; (e) `boot.zswap.enable` asserts `!zramSwap.enable`, so zram must go; (f) zswap compression and dm-crypt both burn the 1/8 OCPU. 
3. **Both disk-backed options (zram above disk swap)**: LRU inversion (article); rejected.

**Recommendation: keep zram only, but fix its surroundings.** Rationale:
- These hosts are small infrastructure nodes (ssh, tang). Nothing in the repo runs on them that has a large cold anonymous working set; the dangerous events are transient spikes (deploy, nix store operations), not steady-state pressure. For a spike on a 1 GiB host with a ~11 MiB/s disk, swapping hundreds of MiB to disk is the slowest possible outcome (300 MiB takes at least 27s at that rate, with sshd and tangd stalling behind it), whereas compressing into zram costs CPU only.
- The article's own exception applies: no disk tier worth using and a userspace OOM daemon (Fedora's model, <https://fedoraproject.org/wiki/Changes/Scale_ZRAM_to_full_memory_size>). It also says that model **only** works with a userspace OOM daemon and no disk swap.
- **Current gap, the real risk:** oomd is not enabled on toot/poot. zram-only without a userspace OOM killer is the combination the article calls the worst case ("you get the hard limit without the clean kill"). Fix this first, independent of any zram vs zswap decision.
- The zswap + disk layout would be the better choice if (i) deploys or evaluation must run on the host, or (ii) the hosts gain real services with a large cold heap, or (iii) the Micro shape turns out to have much higher IOPS than the Balanced 47 GB figure above (benchmark it first). Then use: a 2 GiB `randomEncryption` swap partition before `/nix` in the disko layout, `boot.zswap.enable = true; boot.zswap.maxPoolPercent = 20;`, `zramSwap.enable = false`, swappiness about 60-100, and keep oomd. Not recommended now.

### 4b.3 Concrete sizing and values (all **[INFERENCE]** starting points; no source gives numbers for a 1 GiB host)

| Setting | Value | Why |
|---|---|---|
| `zramSwap.memoryPercent` | **100** (about 0.95 GiB virtual) **only with oomd running**; 50 (the module default) if oomd stays off | Fedora does 100% with oomd; kernel doc says more than 2x RAM is pointless. Virtual size 150% is rejected: at the kernel doc's 2:1 expectation a full 1.4 GiB device would hold about 700 MiB of RAM, leaving about 250 MiB for everything else. At 100%, full zram costs about 470 MiB (2:1) or about 310 MiB (3:1), leaving 480-640 MiB. About 0.1% of `disksize` is used when idle (kernel doc). |
| `zramSwap.algorithm` | **zstd** (keep) | RAM, not CPU, is the binding constraint, and compression only runs on cold pages being evicted. lz4 compresses faster but ratios are lower (typically about 2:1 vs about 2.5-3:1 **[INFERENCE]**). Switch to lz4 if you see kswapd or `steal` time saturating the 1/8 OCPU during spikes (`vmstat 1`, `/proc/pressure/cpu`). Decompression of both is fast. |
| `zramSwap.priority` | leave 5 | One swap device. |
| zram `mem_limit` / `zram-resident-limit` | do not set | A resident cap makes zram refuse stores while its free slots still look available, recreating the Cloudflare effect **[INFERENCE]**. Bound the RAM use with the virtual size instead. |
| `boot.kernelParams` | `zswap.enabled=0` | The repo does this on bootstrap and nous; the kernel default is off (`CONFIG_ZSWAP_DEFAULT_ON` unset in the 6.18 NixOS config) but make it explicit like the other zram hosts. |
| `vm.swappiness` | **133** | Kernel doc formula: if swap IO is r times faster than filesystem IO, swappiness = 200 r / (1 + r); r = 2 gives 133. Here swap is RAM while the filesystem is a throttled volume, but compression is paid on a weak shared vCPU, so r = 2 rather than higher. Goal: push cold anonymous pages to zram before evicting the file-backed pages sshd, tangd and nix need. Lower to 100 if CPU pressure from kswapd shows up. |
| `vm.page-cluster` | **0** | zram pages have no locality (article); the repo already sets this on bootstrap and nous. |
| `vm.min_free_kbytes` | **16384** | Kernel default is derived from lowmem (about 4 MiB on 1 GiB, from the sqrt(lowmem_kbytes * 16) rule **[INFERENCE: formula not in the doc excerpt I read]**); too low means direct reclaim and allocation failures for atomic allocations while zram compresses. 16 MiB is about 1.7% of RAM; doc warns "too high will OOM your machine instantly", so never go beyond about 5%. |
| `vm.watermark_scale_factor` | **50** (0.5%, about 5 MiB between watermarks, default 10) | Wake kswapd earlier so spikes hit direct reclaim less often; raise only if `allocstall_*` in `/proc/vmstat` keeps rising. |
| `vm.watermark_boost_factor` | leave default | No THP use here; boost is for fragmentation. |
| `vm.dirty_background_bytes` / `vm.dirty_bytes` | **32 MiB / 96 MiB** | The default 10% / 20% of available memory is about 60 / 120 MiB on a host this small, but dirty pages cannot be reclaimed until written; at the derived 22.5 MB/s volume throughput, 96 MiB drains in about 4s. Keeps a closure copy to `/nix` from filling RAM with dirty page cache. `/nix` is mounted with `commit=60` (oci.nix), which only affects the ext4 journal. |
| `vm.overcommit_memory` | leave 0 | zram `disksize` counts as swap in the heuristic, so it is slightly more permissive; never use mode 2 with zram. |
| `vm.vfs_cache_pressure` | leave 100 | |
| MGLRU `min_ttl_ms` | **1000** | Unlike the other hosts, here it is useful: the kernel doc says N=1000 prevents the last second's working set from being evicted and triggers the OOM killer when it cannot be kept, a thrash backstop on a tiny host with no disk fallback. It complements oomd (whose PSI rule waits `DefaultMemoryPressureDurationSec` = 20s in `oomd.nix`). Risk: premature kernel OOM kills during deploys (the largest process, probably a nix-daemon child, goes first). Deploys are repeatable; revert to 0 if kills happen without real pressure. |
| oomd `DefaultMemoryPressureLimit` / duration | keep 60% / 20s from `oomd.nix` (the systemd default limit; Fedora's duration) | PSI is the primary trigger on zram-only hosts; tightening the duration risks killing legitimate short deploy spikes. |
| oomd `SwapUsedLimit` plus `ManagedOOMSwap=kill` | 70%, on the root slice | Needs memory fraction AND swap fraction above the limit (oomd.conf), and acts only where `ManagedOOMSwap=kill`. nixpkgs' oomd module does not set `ManagedOOMSwap`, so without the slice setting `SwapUsedLimit` has no effect. 70% of a 0.95 GiB virtual device is about 660 MiB of swapped data, about 260-330 MiB of RAM. |
| `nix-daemon` cgroup | `MemoryHigh = 384M`, `MemoryMax = 512M`, `MemorySwapMax = 256M` | `oomd.nix` sets 70% / 90% of RAM (about 665 / 855 MiB), too loose for 1 GiB since zram is not charged to the cgroup (article), so a runaway store operation could take the whole host. `MemorySwapMax` bounds how much of the zram device it may use (`memory.swap.max`) **[INFERENCE: applies to any swap device]**. Override with `lib.mkForce` because `oomd.nix` sets plain values. `MemoryLow = 64M` for sshd and logind from `oomd.nix` stays. |
| journald | `SystemMaxUse = 64M`, `RuntimeMaxUse = 32M` | Bounds log growth in page cache and on disk **[INFERENCE: not measured]**. nous sets `Storage = "volatile"` because it must not write; here the root is persistent so a cap is enough. |

### 4b.4 Deploys: what they do to memory, and what to forbid

What the repo does today (`deploy/deploy.nu`): `build-host` builds the disko script and the system closure off-host, then `nixos-anywhere --phases kexec,disko,install --store-paths <disko> <system>` runs against the booted bootstrap live image; the `kexec` phase is a no-op there, `--no-substitute-on-destination` is used when `deploy = "push"`. The live image copies the closure into `/mnt` through its RAM-backed root, hence zram in `bootstrap/default.nix` (its own comment). There is no remote-switch path for already installed hosts in the repo (no `switch-to-configuration`, `nixos-rebuild` or `nix copy` in any `.nix`/`.nu`/`.md` file found by grep), so updates are manual today **[INFERENCE: this reads like a gap rather than a feature]**.

Per step, on a 1 GiB host **[INFERENCE]** unless noted:
- **Install in the bootstrap image**: bounded by dirty page cache plus nix-daemon, the installer's root and `/nix/.rw-store` are tmpfs. The big single store paths (kernel, firmware, glibc locales: `common.nix` adds `en_GB`, `nl_BE` via `i18n.extraLocales`, which is a large path on disk) stream to `/mnt`; the `vm.dirty_*` caps above apply to the installer as well if the bootstrap image gets them.
- **`nix copy` of a new system closure** to an installed host: streams into `/nix`; RAM cost is nix-daemon plus dirty cache; set the dirty caps.
- **`switch-to-configuration switch`** (the pin uses the Rust `switch-to-configuration-ng`, `nixos/modules/system/activation/switchable-system.nix:54`): small; spikes come from `systemctl daemon-reload` (systemd re-exec), service restarts, and the boot loader step (Python `systemd-boot-builder` copying kernel + initrd to the 512 MB ESP). Tens of MiB each; fine.
- **Evaluating or building on the host (`nixos-rebuild switch` run on the host, `nix build`, `nix-instantiate` against the pinned registry nixpkgs)**: a NixOS system evaluation commonly peaks in the 0.4-1+ GiB range **[INFERENCE]**, plus copying the nixpkgs source into the store, plus any local compile. This is what would not fit. `nix.registry.nixpkgs` in `common.nix` points at the pinned source, so `nix run nixpkgs#...` on the host triggers exactly that.
- **Reboot into the new generation**: back to the initrd (4b.1), unlock via tang from the peer or recovery over initrd-ssh (`services.initrd-ssh` port 2222).

Guardrails to put in `oci.nix`:
- Build elsewhere and copy the closure (`nixos-rebuild --target-host` without `--build-host`, or `nix copy` then `switch-to-configuration`): never `--build-host` pointing at toot/poot.
- `nix.settings.max-jobs = 0` so a stray local build fails immediately instead of thrashing **[INFERENCE: Nix semantics of `max-jobs = 0` taken from memory, not read here]**. Caveat: derivations that must build locally (e.g. `allowSubstitutes = false` helpers) are then not buildable on the host; with a complete copied closure none are needed.
- Keep `nix.gc` runs (if any) off peak; GC reads every store path **[INFERENCE]**.

What in the repo would blow past 1 GiB on these hosts, in order of likelihood: (1) evaluation/build on the host (above); (2) an oversized initrd (measure it, 4b.1); (3) enabling `proesmans.health` / `notify` or `build-next` on them: nushell scripts run as units, and `build-next` builds a branch hourly (only enabled on builder today); (4) any new service with a large heap; (5) `/tmp`: `boot.tmp.useTmpfs` is off on these hosts (not set in `oci.nix` or `common.nix`), keep it off (nous sets a capped tmpfs because its root is RAM; here that would only consume RAM).

### 4b.5 Recommended `oci.nix` additions (not applied)

```nix
{ config, lib, modulesPath, ... }:
{
  # Existing imports stay, add oomd. modules/oomd.nix is marked ARCHIVED; either un-archive it or inline it here.
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ../oomd.nix
  ];

  # zram is the only swap device; make "zswap off" explicit like bootstrap and nous.
  boot.kernelParams = [ "zswap.enabled=0" ];

  # 1 GiB RAM: about 0.95 GiB virtual zram, 470 MiB of RAM when full at 2:1. Only valid while oomd runs.
  zramSwap = {
    enable = true;
    algorithm = "zstd"; # lz4 if kswapd saturates the 1/8 OCPU
    memoryPercent = 100;
  };

  boot.kernel.sysctl = {
    "vm.swappiness" = 133; # kernel doc: 200 * r / (1 + r), r = 2
    "vm.page-cluster" = 0; # zram has no locality
    "vm.min_free_kbytes" = 16384;
    "vm.watermark_scale_factor" = 50;
    "vm.dirty_background_bytes" = 32 * 1024 * 1024;
    "vm.dirty_bytes" = 96 * 1024 * 1024;
  };
  # Thrash backstop on a host with no disk fallback; the kernel OOM killer fires if the last second's working set cannot be kept.
  boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 1000;

  # oomd.nix sets the PSI rules (60% / 20s) and the slices. The swap rule needs a unit opt-in as well.
  systemd.oomd.settings.OOM.SwapUsedLimit = "70%";
  systemd.slices."-".sliceConfig.ManagedOOMSwap = "kill";

  # oomd.nix gives nix-daemon 70% / 90% of RAM; far too loose at 1 GiB, and zram is not charged to the cgroup.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = lib.mkForce "384M";
    MemoryMax = lib.mkForce "512M";
    MemorySwapMax = "256M";
  };

  services.journald.settings.Journal = {
    SystemMaxUse = "64M";
    RuntimeMaxUse = "32M";
  };

  # Build elsewhere, copy the closure. A stray local build fails fast instead of thrashing a 1 GiB host.
  nix.settings.max-jobs = 0;
}
```

Notes on the snippet: `boot.kernelParams` and `boot.kernel.sysctl` merge with existing definitions (lists and attrs), `oci.nix` already defines `boot.kernelParams`; fold the line into that list when applying. `systemd.settings.Manager.DefaultMemoryAccounting` is set by `oomd.nix`, which is what makes the cgroup limits work. Verify after applying: `swapon --show`, `zramctl`, `systemctl status systemd-oomd`, `oomctl`, `sysctl vm.swappiness vm.page-cluster`, `cat /sys/kernel/mm/lru_gen/min_ttl_ms`, `cat /proc/pressure/memory`, and watch `free -m` and `zramctl` (DATA vs COMPR vs TOTAL) during a closure copy.

## 5. Validating a host config

Check each item for every host:

1. **zswap enabled while zram swap is active.** Look for `zswap.enabled=1` in `boot.kernelParams` (or `CONFIG_ZSWAP_DEFAULT_ON` kernel) together with `zramSwap.enable = true`. At runtime: `cat /sys/module/zswap/parameters/enabled` and `swapon --show`. Fix: choose one; set `zswap.enabled=0` where zram is used.
2. **zram + disk swap with priorities.** `swapDevices` non-empty plus `zramSwap.enable` = LRU inversion setup (zramSwap.priority default 5 vs disk default priority -2 **[INFERENCE]**, so zram is preferred). Fix: drop zram, use zswap + disk (the article's recommendation). If you must keep both, you need zram writeback plus a timer and a userspace OOM daemon; still discouraged.
3. **Kernel default `CONFIG_ZSWAP_DEFAULT_ON`.** Distro/NixOS kernels may enable zswap by default (article: "most major distributions enable it by default"). Don't assume off; set `zswap.enabled=` explicitly on every host. Also check the compiled default `CONFIG_ZSWAP_COMPRESSOR_DEFAULT` and `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON` (`zcat /proc/config.gz` if available).
4. **Missing backing swap for zswap.** zswap with no swap device has nothing to cache in front of and cannot write back. Require `swapDevices` (partition or swapfile) when zswap is on; on diskless hosts use zram alone + userspace OOM daemon and `zswap.enabled=0`.
5. **Compressor availability at boot.** `zswap.compressor=zstd|lz4` must be available when zswap initializes, or zswap falls back to a default/compressor error in `dmesg`. If compression is a module, **[INFERENCE]** add `boot.initrd.kernelModules = [ "zstd" "zsmalloc" ];` (or `lz4`, `lz4_compress`) so the algorithm is loaded before swap activation. Verify with `dmesg | grep -i zswap` and `cat /sys/module/zswap/parameters/compressor`. For zram, `zramSwap.algorithm` must be in the zram `comp_algorithm` list; the module note says `zstd` needs a newer kernel.
6. **zpool deprecation.** `zswap.zpool=` is obsolete on recent kernels (article: zbud/z3fold and the zpool interface removed upstream; zsmalloc is the only allocator). Remove `zswap.zpool=...` from configs targeting new kernels; keep `zsmalloc` only where the kernel still has zpool. Check `dmesg` for unknown-parameter warnings.
7. **Shrinker.** If you rely on the article's dynamic tiering, set `zswap.shrinker_enabled=1`; the kernel doc says it is off by default.
8. **Pool sizing.** `max_pool_percent` too large on small-RAM hosts (the repo's 50% on a 1 GB image) can starve the system; **[INFERENCE]** pool can only grow as compressed data arrives, but a large cap means the cliff is hit later and memory is held by cold compressed data.
9. **vm.page-cluster / swappiness.** If zram is used, consider `boot.kernel.sysctl."vm.page-cluster" = 0` (see section 3).
10. **OOM management with zram.** Require `systemd.oomd.enable` (or `services.earlyoom.enable`) on any host using zram (article: mandatory pairing). **[INFERENCE]** option names; verify on search.nixos.org.
11. **Encrypted swap.** Confirm what happens to swap on encrypted disks: random-encrypted swap (no hibernation) vs. LUKS swap (hibernation) vs. none; confirm zram `writebackDevice` is itself encrypted or not intended.
12. **Servers/containers.** Prefer zswap; zram memory is not cgroup-charged.
13. **Sizing zram (if kept).** `memoryPercent`/`memoryMax` cap the uncompressed capacity, not RAM used; Fedora uses 100% capped at 8 GB with systemd-oomd; the NixOS default is 50%. Kernel doc: sizes over 2x RAM are pointless.

Quick runtime audit:
```sh
swapon --show; zramctl
cat /sys/module/zswap/parameters/{enabled,compressor,zpool,max_pool_percent,accept_threshold_percent,shrinker_enabled}
sysctl vm.swappiness vm.page-cluster
sudo grep -r . /sys/kernel/debug/zswap/
dmesg | grep -iE 'zswap|zram'
```
