# Hyper-V generation 2 VM, Secure Boot off.
# - CPU: 8 vCPU, nested virtualization on
# - RAM: 8 GiB, Dynamic Memory off
# - Disk: 40 GB
{ config, lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  virtualisation.hypervGuest.enable = true;

  boot.initrd.availableKernelModules = [ "sd_mod" ];

  # Software watchdog; Hyper-V has no emulated hardware watchdog for systemd to arm.
  #
  # NOTE; kvm-intel or kvm-amd loads by itself: udev matches the vmx or svm flag of the CPU. Listing both here made the
  # one that does not match fail with a warning on every boot.
  boot.kernelModules = [ "softdog" ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20; # Boot entries
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;

  ## Limits
  #
  # NOTE; 8 GiB of RAM, zram is the only swap => tmpfs content and anonymous memory leave the RAM only compressed, into
  # zram.
  # Caps: / 50% (filesystems.nix), /tmp 10%, /dev/shm 5%, /run 5%, nix-daemon 45%, user.slice 65%. Sum: 180% of the RAM.
  # zram holds up to 50% of the RAM uncompressed on top: 25% of the RAM at 2:1, 50% when it does not compress. Of that
  # the nix-daemon takes at most 10% of the RAM uncompressed, the rest is left to the sessions and tmpfs.
  # The caps oversubscribe the RAM on purpose, they bound one consumer using that single resource completely. In reality
  # each process allocates parts of every resource and the total effective RAM usage needs to be evaluated, this is what
  # earlyoom does.
  #
  # NOTE; tmpfs pages are charged to the cgroup of the writer, so /, /tmp and /dev/shm count against the nix-daemon and
  # user.slice caps. Swapped out, they count as swap of that cgroup instead.
  #
  # WARN; Percentages are of MemTotal and resolve once: at boot for tmpfs sizes and the zram disksize, at unit load for
  # MemoryHigh/MemoryMax/MemorySwapMax. systemd scales MemorySwapMax by the RAM too, not by the swap size its man page
  # names (measured: 10% => 832204800 bytes with 8127004 KiB of RAM and no swap).
  # REF; https://github.com/systemd/systemd/blob/main/src/core/load-fragment.c (config_parse_memory_limit)
  #
  # SEEALSO; Out of memory, below
  systemd.services.nix-daemon.serviceConfig = lib.mkIf config.nix.daemon.enable {
    MemoryHigh = "40%"; # Of the RAM; reclaim throttles the builds above it
    MemoryMax = "45%"; # Of the RAM; the OOM killer acts above it once the builds also reach MemorySwapMax
    MemorySwapMax = "10%"; # Of the RAM, uncompressed in zram; 5% of the RAM at 2:1
  };

  # No disk swap: nous must not write (much) to the disk.
  zramSwap.enable = true;
  zramSwap.memoryPercent = 50; # Of the RAM, uncompressed
  # NOTE; The kernel leaves zswap off (CONFIG_ZSWAP_DEFAULT_ON unset); in front of zram it would compress every page twice.
  boot.kernelParams = [ "zswap.enabled=0" ];
  boot.kernel.sysctl = {
    # NOTE; Swapping into zram costs CPU, dropping page cache costs a read from the disk later: reclaim prefers swap.
    # 150 weighs swap 3 times cheaper than file IO; the kernel doc maps that as swappiness = 200 x r / (1 + r), r = 3.
    # REF; https://docs.kernel.org/admin-guide/sysctl/vm.html (swappiness)
    "vm.swappiness" = 150;
    # NOTE; Pages in zram have no locality, so reading ahead 8 pages per swap fault only pollutes the swap cache.
    "vm.page-cluster" = 0; # 2^0 = 1 page per swap fault
  };

  # IO accounting is the one systemd leaves off; memory and tasks accounting are on by default.
  systemd.settings.Manager.DefaultIOAccounting = true;

  services.journald.settings.Journal = {
    Storage = "volatile"; # RAM only, below /run/log/journal
    RuntimeMaxUse = "256M";
    RuntimeMaxFileSize = "32M";
    MaxFileSec = "1day";
    MaxRetentionSec = "3day";
    RuntimeKeepFree = "128M";
  };

  systemd.coredump.settings.Coredump.Storage = "none"; # Log the crash, keep no core dump

  boot.tmp.useTmpfs = true;
  boot.tmp.tmpfsSize = "10%";
  boot.devShmSize = "5%";
  # Journal 256M + RuntimeKeepFree 128M fit in 5% (~390 MiB).
  boot.runSize = "5%";

  nix.settings = {
    max-jobs = 2; # Builds at the same time
    # Garbage collect when the store has less than 2 GiB free, until 10 GiB are free.
    min-free = 2 * 1024 * 1024 * 1024; # 2 GiB
    max-free = 10 * 1024 * 1024 * 1024; # 10 GiB
  };

  ## Out of memory
  #
  # NOTE; Evaluation runs on the client, in the cgroup of whoever called nix: an ssh session scope in user.slice. Only the
  # builds run in nix-daemon.service (modules/oom.nix).
  #
  # ERROR; Concurrent nix-instantiate runs in user.slice filled the RAM. Without swap systemd-oomd did not act, and the
  # kernel OOM killer took the small nix-daemon workers (oom_score_adj 250) instead of the evaluators that held the
  # memory;
  # nix-instantiate invoked oom-killer: gfp_mask=0x140cca(GFP_HIGHUSER_MOVABLE|__GFP_COMP), order=0, oom_score_adj=0
  # Out of memory: Killed process 54861 (nix-daemon) total-vm:1658572kB, anon-rss:6616kB, file-rss:4kB, shmem-rss:0kB, UID:0 pgtables:248kB oom_score_adj:250

  # Hard ceiling for the login sessions, so they cannot push system.slice (sshd, nix-daemon) into a global OOM.
  #
  # NOTE; The ceiling is the RAM minus everything outside user.slice that stays resident no matter which process gets
  # killed;
  #   - zram: 25%, its 50% disksize at 2:1. zram memory is charged to no cgroup, also for the pages user.slice swapped
  #     out. Its tmpfs pages stay in zram after any kill.
  #   - /run: 5%, written by system services (journald).
  #   - system.slice and the kernel: 5% (~390 MiB). The 224M MemoryLow of system.slice (modules/oom.nix),
  #     vm.min_free_kbytes (~66 MiB, the kernel derives it) and kernel memory charged to no cgroup (~100 MiB).
  # 100 - 25 - 5 - 5 = 65% (~5.0 GiB).
  #
  # NOTE; At the ceiling the kernel reclaims before it kills: it drops page cache and swaps program memory and tmpfs of
  # user.slice into zram. The OOM killer of user.slice only acts once that fails, eg when zram is full.
  #
  # WARN; 2:1 is what the kernel documentation expects of zram. Git packs and build outputs compress worse, logs and
  # agent history better. The files of the root compressed 1.39:1 when it lived on ext4 on zram (measured 2026-12).
  # REF; https://docs.kernel.org/admin-guide/blockdev/zram.html (disksize)
  #
  # NOTE; No MemoryHigh: the kernel never kills at MemoryHigh, it only reclaims and throttles. Reclaim evicts the page
  # cache of the sessions (the code of shells, tmux, node, nix) and swaps their memory into zram; both come back in on
  # the next fault, then leave again: the sessions thrash until they reach MemoryMax.
  # REF; https://docs.kernel.org/admin-guide/cgroup-v2.html (memory.high)
  #
  # WARN; code-server runs in system.slice: an evaluation started from its terminal escapes this ceiling.
  systemd.slices.user.sliceConfig.MemoryMax =
    assert config.zramSwap.memoryPercent == 50;
    assert config.boot.runSize == "5%";
    assert config.systemd.slices.system.sliceConfig.MemoryLow == "224M";
    "65%"; # Of the RAM

  # Desktop environments spin up dedicated cgroups for processes/process groups, but our ssh shell doesn't. If we tune
  # systemd-oomd to watch the user slice it would kill the entire user (ssh-logind) session. I don't want that because
  # that means losing agent history.
  systemd.oomd.enableUserSlices = lib.mkForce false;
  # Neither the swap rule of modules/oom.nix: it kills the cgroup holding the most swap, on user.slice a whole ssh session.
  # And when that swap is tmpfs, the kill frees none of it.
  systemd.slices."-".sliceConfig.ManagedOOMSwap = lib.mkForce "auto";
  # Kills one process at a time, by process name, before user.slice reaches its ceiling while its tmpfs stays small
  # (EXAMPLE below).
  #
  # NOTE; earlyoom does not look at how much RAM is used. It compares the memory programs hold (AnonPages) with the
  # memory still available (MemAvailable). With t = freeMemThreshold (earlyoom -m) it sends SIGTERM once
  # MemAvailable < t x (MemAvailable + AnonPages): at 50%, once programs hold as much as is still available. SIGKILL
  # at t / 2.
  # Page cache counts as available, so it never triggers earlyoom. tmpfs, zram and kernel memory count as neither, so
  # they shrink what is left to share and make earlyoom act sooner => until earlyoom acts,
  # AnonPages <= (1 - t) x (RAM - that memory).
  # A page swapped out leaves AnonPages or tmpfs, its compressed copy in zram counts as neither: at 2:1 half of the page
  # becomes available.
  # The processes of user.slice also write tmpfs, charged to user.slice: / 50%, /tmp 10%, /dev/shm 5%, /run/user/<uid>
  # 10% (logind default), 75% together. zram is charged to no cgroup and only makes earlyoom act sooner.
  #
  # EXAMPLE; With X the share of the RAM the tmpfs of user.slice holds, user.slice holds at most (1 - t) + X x t of the
  # RAM before earlyoom acts.
  #   - t = 50%, X = 25% (/tmp, /dev/shm and /run/user full, the root empty): 62.5% of the RAM at most => 2.5%
  #     (~200 MiB) under the ceiling.
  #   - t = 50%: earlyoom acts first, 2% under the ceiling, while X <= (0.65 - 0.02 - (1 - 0.5)) / 0.5 = 26%. With more
  #     tmpfs user.slice reaches its ceiling first, and reclaim swaps its tmpfs into zram. Killing a process would not
  #     free tmpfs anyway.
  #   - Without tmpfs use, t = 50% acts at half of what is left in program memory: ~3.6 GiB with ~0.6 GiB of kernel
  #     memory (measured), ~54% of the RAM in use. System processes (code-server, agents) count as well.
  #
  # WARN; The ~200 MiB covers kernel memory charged to user.slice and the growth between two polls (at least 100 ms
  # apart): enough up to ~2 GiB/s, not for the 6 GiB/s earlyoom assumes as worst case.
  #
  # WARN; SIGKILL only follows at 25%. A process that ignores SIGTERM lets user.slice reach its ceiling, and once reclaim
  # fails there the kernel OOM killer of user.slice kills one process inside it.
  #
  # WARN; Shared anonymous memory (memfd, MAP_SHARED) counts as tmpfs but no cap bounds it.
  #
  # HELP; After changing the ceiling or t, recompute the tmpfs share up to which earlyoom acts first;
  # X <= (ceiling - 0.02 - (1 - t)) / t
  #
  # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/meminfo.c#L112
  # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/msg.c#L202
  # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/main.c#L472
  # REF; https://docs.kernel.org/admin-guide/cgroup-v2.html (memory.stat shmem: tmpfs is charged to the writer)
  services.earlyoom = {
    enable = true;
    freeMemThreshold =
      assert config.systemd.slices.user.sliceConfig.MemoryMax == "65%";
      assert lib.elem "size=50%" config.fileSystems."/".options;
      assert config.boot.tmp.tmpfsSize == "10%";
      assert config.boot.devShmSize == "5%";
      assert !(config.services.logind.settings.Login ? RuntimeDirectorySize); # Default 10%
      50; # Percent of MemAvailable + AnonPages
    # NOTE; earlyoom only signals when free memory and free swap are both under their threshold. Free zram says nothing
    # about free RAM: zram takes its RAM as it fills. 100 always passes the swap condition, so earlyoom acts on memory
    # alone.
    # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/main.c#L214 ("-s 100" ignores swap usage)
    # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/main.c#L500
    freeSwapThreshold = 100; # Percent of SwapTotal
    freeSwapKillThreshold = 100; # Default: half of freeSwapThreshold
    # Regexes match the process name (/proc/<pid>/comm, 15 characters).
    # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/kill.c#L24
    extraArgs = [
      "--prefer" # oom_score +300
      "^(nix|nix-instantiate|nix-eval-jobs|nixd|nil)$" # Nix evaluators and Nix language servers
      "--avoid" # oom_score -300
      "^(sshd|systemd|systemd-journald|tmux|bash|zsh|fish)$"
    ];
  };
}
