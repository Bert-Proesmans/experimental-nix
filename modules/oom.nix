# Out-of-memory handling for every host.
#
# NOTE; Three killers act here, each on its own signal:
#   - systemd-oomd => memory pressure (PSI) or swap use of a slice => kills a whole cgroup, every process in it
#   - kernel cgroup OOM killer => a unit at its MemoryMax => kills one process inside that unit
#   - kernel global OOM killer => no memory left anywhere => kills one process, highest oom_score first
# systemd-oomd should act first, the kernel last.
#
# SEEALSO; modules/oci/oci-hardware-slim.nix and host overrides
{ config, lib, ... }:
let
  protected = {
    ManagedOOMPreference = "omit"; # systemd-oomd never picks the unit
    # NOTE; Reclaim takes from other units first, but only within the MemoryLow of the parent slice (system.slice,
    # below).
    MemoryLow = "32M";
  };
  tiny = protected // {
    # NOTE; The kernel OOM killer does not read ManagedOOMPreference, so units with a small footprint also get a low
    # score. In line with what systemd ships for its own daemons: systemd-oomd -900, systemd-journald -250,
    # systemd-udevd -1000.
    OOMScoreAdjust = -250;
  };
in
{
  ## systemd-oomd
  #
  # NOTE; systemd-oomd runs by default but watches nothing until a slice opts in.
  # Pressure rule: when the processes of a slice spend more than 80% of their time stalled on memory (PSI full avg10:
  # share of the last ~10s in which all of them waited on reclaim or refaults) for 20s, the slice loses the descendant
  # leaf cgroup with the most reclaim activity. 80% is the nixpkgs default, 60% the systemd default.
  #
  # NOTE; oomd kills cgroups, every process in the chosen cgroup gets SIGKILL. On user.slice that is a whole ssh session
  # scope, shell and tmux included.
  #
  # WARN; From pressure onset to kill takes ~20-30s (~10s for avg10 to climb, 20s duration, 1s poll). Hosts with the
  # 30s RuntimeWatchdogSec of modules/health may reboot first when PID 1 starves as well (?)
  #
  # REF; https://www.freedesktop.org/software/systemd/man/latest/systemd-oomd.service.html
  # REF; https://www.freedesktop.org/software/systemd/man/latest/oomd.conf.html
  systemd.oomd = {
    enableSystemSlice = true;
    enableUserSlices = true;
    # Fedora's value, systemd's default is 30s.
    # REF; https://src.fedoraproject.org/rpms/systemd/blob/rawhide/f/10-oomd-defaults.conf
    settings.OOM.DefaultMemoryPressureDurationSec = "20s";
  };

  # If memory and swap both go above SwapUsedLimit (90%, default), kill the cgroup holding the most swap.
  #
  # WARN; Ignored on a host without swap!
  #
  # WARN; Swapped out tmpfs pages count as swap of the cgroup that wrote them. The rule may pick that cgroup, and
  # killing it frees none of the tmpfs.
  systemd.slices."-".sliceConfig.ManagedOOMSwap = "kill";

  ## Protected units
  #
  # ssh, logging, logins, network and DNS are important for host connectivity.
  #
  # NOTE; sshd gets no OOMScoreAdjust. Its listener sets itself to -1000 and hands the value it started with to every
  # session, so a value here would also reach the login shells and everything started from them.
  # REF; https://github.com/openssh/openssh-portable/blob/V_10_6_P2/platform-listen.c (oom_adjust_setup, oom_adjust_restore)
  # REF; https://github.com/openssh/openssh-portable/blob/V_10_6_P2/openbsd-compat/port-linux.c (oom_adjust_setup)
  #
  # WARN; Do not follow the advice to set OOMScoreAdjust = -1000 on the sshd unit: every ssh session becomes unkillable!
  # REF; https://discourse.nixos.org/t/ensuring-sshd-is-never-oomd/29930
  systemd.services.sshd = lib.mkIf config.services.openssh.enable { serviceConfig = protected; };
  systemd.services.systemd-journald.serviceConfig = protected;
  systemd.services.systemd-logind.serviceConfig = tiny;
  systemd.services.systemd-networkd = lib.mkIf config.systemd.network.enable {
    serviceConfig = tiny;
  };
  systemd.services.systemd-resolved = lib.mkIf config.services.resolved.enable {
    serviceConfig = tiny;
  };

  # NOTE; MemoryLow only protects within the MemoryLow of the parent: without one on system.slice the protection above
  # does nothing. It must hold the 5 units above and the 64M of systemd-oomd itself (MemoryLow= of its unit).
  # 5 x 32M + 64M = 224M.
  # REF; https://docs.kernel.org/admin-guide/cgroup-v2.html (memory.low)
  systemd.slices.system.sliceConfig.MemoryLow =
    assert protected.MemoryLow == "32M";
    "224M";

  ## Nix builds
  #
  # NOTE; Builds run inside the cgroup of nix-daemon.service: every client connection is a forked worker and the
  # builders are its children. The Nix setting use-cgroups (a cgroup per build) is off. Evaluation runs on the client,
  # in the cgroup of whoever called nix (eg an ssh session scope in user.slice).
  # REF; https://nix.dev/manual/nix/latest/command-ref/conf-file (use-cgroups)
  # REF; https://github.com/NixOS/nixpkgs/pull/339310 ("the evaluation happens on the client")
  #
  # NOTE; At MemoryMax the kernel OOM killer kills one process of that cgroup, the one with the highest oom_score, and
  # OOMPolicy=continue keeps the service running. systemd-oomd (pressure rule on system.slice) instead kills the whole
  # cgroup: every build of every client and the daemon. nix-daemon.socket starts the service again on the next request.
  # REF; https://github.com/NixOS/nix/issues/10374
  #
  # NOTE; Builds are the first victim of the kernel: 250 is above the 100 of user@.service (the user manager) and the 0
  # of ssh sessions (see sshd above), so a build dies before a session does. srvos uses 250 for the same reason.
  # REF; https://github.com/nix-community/srvos/blob/main/nixos/common/nix.nix
  #
  # WARN; The kernel adds 250/1000 of RAM + swap to the score of _every_ nix-daemon process, whatever its size. An idle
  # worker of a few MB outranks any session process using less than a quarter of RAM + swap, so several mid-sized
  # evaluators in user.slice are not killed first. That is what hung nous!
  # REF; https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/mm/oom_kill.c?h=v6.18.66 (oom_badness)
  systemd.services.nix-daemon = lib.mkIf config.nix.daemon.enable {
    serviceConfig = {
      OOMScoreAdjust = 250;
      OOMPolicy = "continue"; # Keep the service running when the kernel kills one of its processes
      MemoryHigh = lib.mkDefault "70%"; # Of the RAM; reclaim throttles the builds above it
      MemoryMax = lib.mkDefault "90%"; # Of the RAM; the kernel OOM killer acts above it
    };
  };
}
