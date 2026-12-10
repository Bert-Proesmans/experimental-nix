# Out-of-memory handling for every host.
{ lib, ... }:
let
  # The units that keep a host reachable and diagnosable.
  # ManagedOOMPreference=omit: systemd-oomd never picks the unit. The kernel OOM killer does not read it, so the units with
  # a small footprint also get a low OOMScoreAdjust (systemd-oomd ships -900, journald -250, udevd -1000).
  # MemoryLow: reclaim takes from other units first, but only within the MemoryLow of the parent slice (system.slice,
  # below).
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
    # systemd-oomd runs by default, but watches nothing until a slice opts in. Pressure rule: a slice whose memory
    # pressure (PSI full avg10) stays above 80% (the nixpkgs value on these slices) for 20 s loses its descendant with the
    # most reclaim activity. DefaultMemoryPressureLimit of oomd.conf does not apply to them.
    enableSystemSlice = true;
    enableUserSlices = true;
    settings.OOM.DefaultMemoryPressureDurationSec = "20s";
  };

  # Swap rule, the backstop: memory and swap both above SwapUsedLimit (90%) kills the biggest swap user, on any slice.
  # A host without swap ignores it.
  systemd.slices."-".sliceConfig.ManagedOOMSwap = "kill";

  # sshd gets no OOMScoreAdjust: it sets its own listener to -1000 and hands the value it started with to every session,
  # so a value here would also reach the login shells.
  systemd.services.sshd.serviceConfig = protected;
  systemd.services.systemd-journald.serviceConfig = protected;
  systemd.services.systemd-logind.serviceConfig = tiny;
  systemd.services.systemd-networkd.serviceConfig = tiny;
  systemd.services.systemd-resolved.serviceConfig = tiny;

  # The protection above and the 64M of systemd-oomd itself must fit in the parent: 5 x 32M + 64M.
  systemd.slices.system.sliceConfig.MemoryLow = "224M";

  # Builds are the first victim: the kernel prefers them, a runaway build is throttled and then killed inside the cgroup
  # of the daemon, and a killed build does not stop the daemon.
  systemd.services.nix-daemon.serviceConfig = {
    OOMScoreAdjust = 250;
    OOMPolicy = "continue";
    MemoryHigh = lib.mkDefault "70%";
    MemoryMax = lib.mkDefault "90%";
  };
}
