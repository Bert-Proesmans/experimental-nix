{ config, lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  # Generation 2 Hyper-V virtual machine (UEFI, SCSI disks, synthetic NIC).
  # Hyper-V VM settings: Secure Boot off, Dynamic Memory off for predictable build performance, Nested virtualization (ExposeVirtualizationExtensions) on.
  virtualisation.hypervGuest.enable = true;

  # Paravirtual storage (hv_storvsc) and network (hv_netvsc) come from the hypervGuest module.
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

  # No physical hardware, so no firmware blobs are required.

  # Compressed cache in front of the swap partition (filesystems.nix); its shrinker moves cold pages on to the disk.
  # NOTE; The module leaves out zswap.zpool on kernel 6.18+, which only has zsmalloc.
  boot.zswap.enable = true;

  # Root, /nix and swap share one VHDX.
  # WARN; Assumes starting points, not measured values. Check them with;
  # vmstat 1
  # Also read /proc/pressure/memory and /sys/kernel/debug/zswap/.
  boot.kernel.sysctl = {
    # Swap and file IO cost the same on the shared disk.
    # HELP; zswap hits are cheaper still; raise towards 133 only if they dominate.
    "vm.swappiness" = 100;
    # No swap readahead: zswap decompresses per page, and the disk has no seek penalty to amortise.
    "vm.page-cluster" = 0;
    # Absolute caps instead of 10%/20% of available memory, so a store write-out cannot queue ahead of swap IO.
    "vm.dirty_background_bytes" = 256 * 1024 * 1024; # 256 MiB
    "vm.dirty_bytes" = 1024 * 1024 * 1024; # 1 GiB
  };

  # Reclaim freed blocks on the (dynamic) VHDX.
  services.fstrim.enable = true;

  ## Out of memory
  #
  # NOTE; Evaluation runs on the client, in the cgroup of whoever called nix: an ssh session scope in user.slice. Only the
  # builds run in nix-daemon.service (modules/oom.nix).

  # Desktop environments spin up dedicated cgroups for processes/process groups, but our ssh shell doesn't. If we tune
  # systemd-oomd to watch the user slice it would kill the entire user (ssh-logind) session. I don't want that because
  # that means losing agent history.
  systemd.oomd.enableUserSlices = lib.mkForce false;

  # Kills one process at a time, by process name.
  #
  # NOTE; earlyoom does not look at how much RAM is used. It compares the memory programs hold (AnonPages) with the
  # memory still available (MemAvailable): SIGTERM once MemAvailable < freeMemThreshold x (MemAvailable + AnonPages),
  # SIGKILL at half of it. Page cache counts as available, so it never triggers earlyoom.
  # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/meminfo.c#L112
  # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/msg.c#L202
  # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/main.c#L472
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 10; # Default; percent of MemAvailable + AnonPages
    # NOTE; earlyoom acts only when free memory _and_ free swap are below their thresholds. It must act before the swap
    # rule of systemd-oomd (modules/oom.nix), which kills the cgroup holding the most swap (a whole session scope) once
    # memory and swap use both pass SwapUsedLimit.
    # REF; https://github.com/rfjakob/earlyoom/blob/v1.9.0/meminfo.c#L119
    freeSwapThreshold =
      assert !(config.systemd.oomd.settings.OOM ? SwapUsedLimit); # Default 90%
      15; # Percent of the swap; earlyoom acts at 85% swap use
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
