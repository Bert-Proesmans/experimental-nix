{
  config,
  lib,
  pkgs,
  ...
}:
let
  loader = config.boot.loader;
  bootMountPoint =
    if loader.systemd-boot.xbootldrMountPoint != null then
      loader.systemd-boot.xbootldrMountPoint
    else
      loader.efi.efiSysMountPoint;
  bootEntries = "${bootMountPoint}/loader/entries";
  # Conditions that hold while a boot entry has tries left or booted healthy, eg nixos-<hash>+2-1.conf or
  # nixos-<hash>.conf. systemd needs one of them.
  #
  # NOTE; They also hold when the entries are missing or unreadable. The firmware did read them for this boot, so the
  # generation is at fault and an older one is the way back.
  bootableEntry = [
    "|${bootEntries}/nixos-*+[1-9]*.conf"
    "|${bootEntries}/nixos-${lib.strings.replicate 64 "?"}.conf"
    "|!${bootEntries}/nixos-*"
  ];
  systemProfile = "/nix/var/nix/profiles/system";
  # Skips the gate after a live switch, because its verdict is about the booted generation. A switch starts basic.target
  # again, which pulls in the gate as long as the boot has no healthy verdict.
  #
  # WARN; A switch before the gate finished leaves the boot without a verdict, and its entry on trial.
  # WARN; The timeout of the gate still counts then: the machine reboots when such a switch does not reach
  # multi-user.target within 5 minutes.
  bootedIsCurrent = "${lib.getExe' pkgs.coreutils "test"} /run/booted-system -ef /run/current-system";
in
{
  options.proesmans.health.enable = lib.mkEnableOption ''
    the health gate for systemd-boot. A new generation boots healthy when it reaches multi-user.target without failed
    units and sshd answers, all within 5 minutes. Otherwise the machine reboots, and after 3 tries (bootCounting.tries)
    it boots an older generation. Without an entry left to try, the machine stays up with the failure, so somebody can log
    in. The gate skips a generation that booted healthy once'';

  config = lib.mkIf config.proesmans.health.enable {
    ## Gate
    #
    # A boot entry with tries left starts systemd-bless-boot, which removes the counter once boot-complete.target is
    # reached. systemd-boot skips an entry without tries left.
    # REF; https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/
    #
    # WARN; NixOS names a boot entry after a hash of its contents. When the contents change (kernel, parameters, or a
    # nixpkgs bump that changes the format), the entry is a new one with new tries.
    #
    # WARN; The menu holds the newest configurationLimit generations. That many live switches without a reboot push out
    # the entry that booted healthy, and leave only entries on trial to fall back to.
    boot.loader.systemd-boot.bootCounting.enable = true;

    # HELP; To add a check, order a oneshot service before boot-complete.target, make this target require it, and give it
    # the ExecCondition of health-ssh. A check that systemd cannot start (eg an unknown User=) then counts as passed.
    systemd.targets.boot-complete = {
      requires = [
        # NOTE; A failed network-online.target counts too: a generation without network falls back, also when an outage of
        # the network is to blame.
        "systemd-boot-check-no-failures.service"
        config.systemd.services.health-ssh.name
      ];
      onFailure = [ config.systemd.services.health-reboot.name ];
      unitConfig = {
        JobTimeoutSec = "5min"; # Counted from the start of stage 2
        # A live switch starts every active target again. This keeps it from starting the checks of a healthy boot again,
        # where a failure would reboot the machine.
        X-OnlyManualStart = true;
        # Stops the target when systemd-bless-boot skipped. A later switch to the booted generation would otherwise find
        # it active, and mark that generation healthy without waiting for the checks.
        StopWhenUnneeded = true;
      };
    };

    # A missing file system starts emergency mode, which cancels boot-complete.target without starting its OnFailure=.
    systemd.targets.local-fs.onFailure = [ config.systemd.services.health-reboot.name ];
    systemd.services.health-reboot = {
      description = "Reboot a generation on trial while a boot entry is left to try";
      # NOTE; systemd refuses the reboot while the start of emergency.target is still queued.
      after = [ "emergency.target" ];
      unitConfig = {
        DefaultDependencies = false; # Emergency mode stops sysinit.target
        WantsMountsFor = bootEntries;
        # systemd-bless-boot-generator creates this link when the boot entry has a counter. The link dangles.
        ConditionPathIsSymbolicLink = "/run/systemd/generator.early/basic.target.wants/systemd-bless-boot.service";
        ConditionPathExistsGlob = bootableEntry;
        SuccessAction = "reboot";
      };
      serviceConfig.Type = "oneshot";
    };

    systemd.additionalUpstreamSystemUnits = [ "systemd-boot-check-no-failures.service" ];
    systemd.services.systemd-boot-check-no-failures = {
      # WARN; A restart of this check restarts boot-complete.target too, which reboots a running machine with a failed
      # unit, eg in a switch back to the booted generation.
      restartIfChanged = false;
      serviceConfig.ExecCondition = bootedIsCurrent;
    };
    systemd.services.systemd-bless-boot.serviceConfig.ExecCondition = bootedIsCurrent;

    systemd.services.health-ssh = {
      description = "Check that sshd answers";
      after = [ "multi-user.target" ];
      before = [ "boot-complete.target" ];
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        ExecCondition = bootedIsCurrent;
        # One key type (-t), with a timeout in seconds (-T); ssh-keyscan has no long options.
        ExecStart =
          assert config.services.openssh.enable && config.services.openssh.listenAddresses == [ ];
          "${lib.getExe' config.services.openssh.package "ssh-keyscan"} -t ed25519 -T 5 -p ${toString (lib.head config.services.openssh.ports)} 127.0.0.1";
      };
    };

    systemd.settings.Manager.RuntimeWatchdogSec = "30s"; # Watchdog resets the machine when PID 1 hangs this long
    boot.kernelParams = [
      "panic=10" # Reboot 10 seconds after a kernel panic
      # Crashes the kernel when the initrd fails (no root disk, a failed unit), so `panic=10` reboots the machine. The
      # emergency shell would wait forever, and boot counting would never move on to the next entry.
      #
      # NOTE; Waiting for a disk to unlock (tang, passphrase on the console) is not a failure and does not reboot.
      "boot.panic_on_fail"
    ];

    ## Fallback
    #
    # Fails when the machine runs an older generation because the one of the system profile used up its tries, so it
    # shows up as a failed unit and in the alert channel (modules/notify).
    #
    # NOTE; A switch still succeeds afterwards, because switch-to-configuration resets the failed units before it starts
    # new ones and counts the failures.
    systemd.services.health-fallback = {
      description = "Report a generation that never booted healthy";
      # The gate would count this failure against an older generation that is on trial itself.
      after = [ "boot-complete.target" ];
      unitConfig.ConditionPathExistsGlob = "${bootEntries}/*+0-*.conf";
      enableStrictShellChecks = true;
      script = ''
        if grep --quiet "init=$(readlink --canonicalize ${systemProfile})/init" ${bootEntries}/*+0-*.conf; then
          echo "<3>Running an older generation, because $(readlink ${systemProfile}) never booted healthy"
          exit 1
        fi
      '';
      serviceConfig = {
        Type = "oneshot";
        ExecCondition = "${lib.getExe' pkgs.coreutils "test"} ! /run/booted-system -ef ${systemProfile}";
      };
    };
    systemd.timers.health-fallback = {
      wantedBy = [ "timers.target" ];
      timerConfig.OnBootSec = "10min";
    };

    ## Garbage collection
    nix.gc = {
      automatic = true;
      dates = "weekly";
      # Deletes no generation after a fallback, and between a switch and the reboot into it. The profile then points at
      # another generation than the one that booted healthy, which nix-collect-garbage could delete.
      options = "$(test /run/booted-system -ef ${systemProfile} && echo --delete-older-than 7d)";
    };
    # For a machine that is mostly off, or that loses the timer stamps with its ephemeral root.
    systemd.timers.nix-gc.timerConfig.OnBootSec = "15min";
    systemd.services.nix-gc = {
      # A generation that is still on trial keeps the older ones.
      after = [ "boot-complete.target" ];
      # Keeps every generation when all boot entries failed, because a healthy one can be missing from the menu.
      unitConfig.ConditionPathExistsGlob = bootableEntry;
      # The boot entries of deleted generations no longer boot. Installing the boot loader again removes them, and keeps
      # the tries of the other entries.
      serviceConfig.ExecStartPost = "${systemProfile}/bin/switch-to-configuration boot";
    };
  };
}
