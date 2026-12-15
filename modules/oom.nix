# Out-of-memory handling for every host.
{ lib, ... }:
let
  protected = {
    # ManagedOOMPreference=omit: systemd-oomd never picks the unit for killing.
    ManagedOOMPreference = "omit";
    # MemoryLow: reclaim takes from other units first, but only within the MemoryLow of the parent slice (system.slice,
    # below).
    MemoryLow = "32M";
  };
  tiny = protected // {
    # NOTE; The kernel OOM killer does not read the unit configurations, so units with a small footprint also get
    # a low OOMScoreAdjust (systemd-oomd ships -900, journald -250, udevd -1000).
    OOMScoreAdjust = -900;
  };
in
{
  systemd.oomd = {
    # systemd-oomd runs by default, but watches nothing until a slice opts in. Pressure rule: a slice whose memory
    # pressure (PSI full avg10) stays above 80% (the nixpkgs value on these slices) for 20s loses its descendant with the
    # most reclaim activity.
    enableSystemSlice = true;
    enableUserSlices = true;
    settings.OOM.DefaultMemoryPressureDurationSec = "20s";
  };

  # Memory and swap both above SwapUsedLimit (90%) kills the biggest swap user, on any slice.
  systemd.slices."-".sliceConfig.ManagedOOMSwap = "kill";

  # sshd gets no OOMScoreAdjust: it sets its own listener to -1000 and hands the value it started with to every session,
  # so a value here would also reach the login shells.
  systemd.services.sshd.serviceConfig = protected;
  systemd.services.systemd-journald.serviceConfig = protected;
  systemd.services.systemd-logind.serviceConfig = tiny;
  systemd.services.systemd-networkd.serviceConfig = tiny;
  systemd.services.systemd-resolved.serviceConfig = tiny;

  # The protection above and the 64M of systemd-oomd itself must fit in the parent slice: 5 x 32M + 64M.
  systemd.slices.system.sliceConfig.MemoryLow = "224M";

  # NOTE; The Nix setting use-cgroups is off by default (when on, it creates a _new_ cgroup for each build).
  # All builds run inside the cgroup of the daemon unit (they are forked from it), so the settings apply to every build.
  # What eventually happens is the process using the _most_ RAM will be killed when oom-kill triggers.
  # If this cascades into a full service kill, the next request on the daemon socket will restart the service.
  systemd.services.nix-daemon.serviceConfig = {
    OOMScoreAdjust = 250;
    # Keep the service running even if one process got killed by OOM.
    OOMPolicy = "continue";
    MemoryHigh = lib.mkDefault "70%";
    MemoryMax = lib.mkDefault "90%";
  };
}
