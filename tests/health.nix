# Health of a generation in VMs, modelled on `systemd-boot-counting` in nixpkgs:
#   nix-build ci.nix -A tests.health
#   $(nix-build ci.nix -A tests.health.driverInteractive)/bin/nixos-test-driver
#
# `socket` and `daemon` are plain VMs with sshd started by socket activation and as a daemon. `machine` boots through
# systemd-boot with boot counting, and goes through generations. After the first, the only reboot by hand is the one that
# starts a generation; the reboots that get it out of a bad generation are the module's:
# 1. a healthy boot is blessed, a healthy new generation too, and the cleanup after it prunes to `keepGenerations`;
# 2. after it the checks run on a timer; a failing check is an alert and no reboot, and stops being one when it passes;
# 3. a generation with a check that fails at once, and one with a check that does not finish in time, reboot by
#    themselves `tries` times, after which the loader boots the previous generation; the cleanup removes the failed one;
# 4. a blessed generation that fails its checks stays up, and so does a generation without a boot entry to fall back to.
#
# Boots are counted on the serial console, which the test driver keeps whole: the guest prints BOOT-START at
# multi-user.target and BOOT-SETTLED after the cleanup. Every boot also sends one banner on the root shell channel, and
# the driver reads one banner per connect, so after automatic reboots there is one connect per boot to catch up with.
#
# Alerts are a stub of the template that the notify module provides, which records what it was started for.
{ inputs, lib }:
let
  pkgs = import inputs.nixos { };

  # Booting through systemd-boot makes the test build a disk image in a VM of its own (vmTools.runInLinuxVM). It hangs on
  # nested KVM for the same reason as the VMs of the test, see below, and `defaults` do not reach it: observed here, it
  # stops after "loading kernel modules..." and never ends. Give it the same two workarounds. Remove together with them.
  vmToolsOverlay = final: prev: {
    vmTools = prev.vmTools.override {
      customQemu = final.writeShellScript "qemu-nested-kvm-workaround" ''
        args=()
        while [ $# -gt 0 ]; do
          case "$1" in
            -append) args+=(-append "$2 lapic=notscdeadline"); shift 2 ;;
            *) args+=("$1"); shift ;;
          esac
        done
        exec ${final.qemu}/bin/qemu-system-x86_64 -machine accel=kvm:tcg -cpu max,-kvmclock "''${args[@]}"
      '';
    };
  };

  tries = 2;
  # A boot of the VM takes seconds, a failing check waits for this once per try.
  gracePeriod = "30s";
  interval = "10s";
  broken = "/var/lib/health-test-broken";
  alerts = "/var/lib/health-test-alerts";

  # The configuration of a generation, whatever VM it is booted in.
  generation =
    { lib, pkgs, ... }:
    {
      imports = [ ../modules ];

      health.enable = true;
      # What is healthy can be changed from the test, without another generation.
      health.checks.flag = {
        command = [
          "${pkgs.coreutils}/bin/test"
          "!"
          "-e"
          broken
        ];
        readOnlyPaths = [ "/var/lib" ];
      };
      services.openssh.enable = true; # For the baseline check that it answers

      boot.loader.systemd-boot.bootCounting.tries = tries;
      systemd.targets.boot-complete.unitConfig.JobTimeoutSec = gracePeriod;
      systemd.timers.health-runtime.timerConfig = {
        OnActiveSec = interval;
        OnUnitInactiveSec = interval;
      };

      # The module alerts through the notify module when that is enabled; its delivery is replaced by a record.
      services.notify = {
        enable = true;
        discord.alert.webhookUrlFile = "/run/secrets/alert";
        discord.log.webhookUrlFile = "/run/secrets/log";
      };
      systemd.services."notify-alert@" = lib.mkForce {
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.writeShellScript "alert" ''echo "$MONITOR_UNIT $MONITOR_SERVICE_RESULT" >> ${alerts}''} %i";
        };
      };
    };

  # What `machine` boots: through systemd-boot.
  bootable =
    { pkgs, ... }:
    {
      imports = [ generation ];

      virtualisation.useBootLoader = true;
      virtualisation.useEFIBoot = true;
      boot.loader.systemd-boot.enable = true;
      boot.loader.efi.canTouchEfiVariables = true;
      system.switch.enable = true;
      nix.enable = true;
      # Needed to persist the machine-id between reboots, and it must be valid.
      environment.etc."machine-id".text = "1234567890abcdef1234567890abcdef\n";

      systemd.services =
        let
          marker = text: {
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Type = "oneshot";
              StandardOutput = "journal+console";
              ExecStart = pkgs.writeShellScript "marker" ''echo "${text} $(readlink -f /run/current-system)"'';
            };
          };
        in
        {
          boot-start = marker "BOOT-START";
          boot-settled = marker "BOOT-SETTLED" // {
            requires = [ "health-cleanup.service" ];
            after = [ "health-cleanup.service" ];
            unitConfig.DefaultDependencies = false;
          };
        };
    };

  # Generations that are never started, only booted by `machine`: do not build a disk image for them.
  unstarted =
    { lib, pkgs, ... }:
    {
      system.build.vm = lib.mkForce (
        pkgs.runCommand "unstarted-vm" { meta.mainProgram = "unstarted"; } ''
          mkdir -p $out/bin
          echo : > $out/bin/unstarted
          chmod +x $out/bin/unstarted
        ''
      );
    };

  # sshd is not part of what boots: no boot entries to clean up.
  plain = {
    imports = [ generation ];
    systemd.services.health-cleanup.enable = false;
  };
in
{
  name = "health";
  hostPkgs = pkgs;

  # Nested KVM (Hyper-V guest) hangs the L2 boot on L1 kernels 6.18 and newer, see
  # https://github.com/NixOS/nixpkgs/issues/571838. Remove when that is fixed.
  defaults.virtualisation.qemu.options = [ "-cpu max,-kvmclock" ];
  defaults.boot.kernelParams = [ "lapic=notscdeadline" ];

  defaults.nixpkgs.overlays = [
    vmToolsOverlay
    (final: _: {
      writeNushellApplication = final.callPackage lib.build-support.writeNushellApplication { };
    })
  ];

  nodes = {
    socket = {
      imports = [ plain ];
      services.openssh.startWhenNeeded = true;
    };
    daemon.imports = [ plain ];

    machine =
      { nodes, ... }:
      {
        imports = [ bootable ];
        # The other generations have to be in the store of the VM.
        system.extraDependencies = map (name: nodes.${name}.system.build.toplevel) [
          "good2"
          "good3"
          "bad_fast"
          "bad_slow"
        ];
      };

    # Healthy generations, different from the machine and from each other.
    good2 = {
      imports = [
        bootable
        unstarted
      ];
      environment.etc."generation".text = "good2";
    };
    good3 = {
      imports = [
        bootable
        unstarted
      ];
      environment.etc."generation".text = "good3";
    };

    # A check that fails at once.
    bad_fast =
      { pkgs, ... }:
      {
        imports = [
          bootable
          unstarted
        ];
        health.checks.broken.command = [ "${pkgs.coreutils}/bin/false" ];
      };

    # A check that does not finish in time.
    bad_slow =
      { pkgs, ... }:
      {
        imports = [
          bootable
          unstarted
        ];
        health.checks.broken.command = [
          "${pkgs.coreutils}/bin/sleep"
          "infinity"
        ];
      };
  };

  testScript =
    { nodes, ... }:
    ''
      import re
      import time

      profile = "/nix/var/nix/profiles/system"
      broken = "${broken}"
      alerts_file = "${alerts}"
      tries = ${toString tries}
      good1 = "${nodes.machine.system.build.toplevel}"
      good3 = "${nodes.good3.system.build.toplevel}"
      good2 = "${nodes.good2.system.build.toplevel}"
      bad_fast = "${nodes.bad_fast.system.build.toplevel}"
      bad_slow = "${nodes.bad_slow.system.build.toplevel}"

      banners = [0]  # Banners read from the root shell channel; one per boot.


      def count(pattern):
          return len(re.findall(pattern, machine.get_console_log()))


      def wait_for(condition, what, timeout=300):
          deadline = time.monotonic() + timeout
          while not condition():
              assert time.monotonic() < deadline, f"timed out waiting for {what}"
              time.sleep(1)


      def attach():
          # Catch up with the boots that happened without the driver being on the shell.
          while banners[0] < count("BOOT-START "):
              machine.connected = False
              machine.connect()
              banners[0] += 1


      def generations():
          links = machine.succeed("ls /nix/var/nix/profiles")
          return sorted(int(n) for n in re.findall(r"^system-(\d+)-link$", links, re.M))


      def entries(generation):
          out = machine.succeed(
              f"grep --files-with-matches 'version Generation {generation} ' /boot/loader/entries/*.conf || true"
          )
          return [line.split("/")[-1] for line in out.split()]


      def blessed(generation):
          return all("+" not in entry for entry in entries(generation))


      def alerts():
          return machine.succeed(f"cat {alerts_file} 2>/dev/null || true").split("\n")[:-1]


      def stage(path):
          machine.succeed(f"nix-env -p {profile} --set {path}")
          machine.succeed(f"{path}/bin/switch-to-configuration boot")


      def fails_and_falls_back(bad, result):
          before = count(f"BOOT-SETTLED {good3}")
          starts = count(f"BOOT-START {bad}")
          stage(bad)
          machine.reboot()  # The last by hand: the next boots are the module's.
          wait_for(lambda: count(f"BOOT-SETTLED {good3}") > before, "the fallback to settle")
          attach()
          assert count(f"BOOT-START {bad}") - starts == tries, count(f"BOOT-START {bad}")
          # How the boot of the generation was judged red, as systemd says it.
          assert count(f"boot-complete.target: Job boot-complete.target/start failed with result '{result}'") == tries
          machine.succeed(f"test $(readlink -f /run/current-system) = {good3}")
          # The cleanup makes the profile match the running generation again, and drops the failed one, boot entry included.
          assert generations() == [2, 3], generations()
          machine.succeed(f"test $(readlink -f {profile}) = {good3}")
          assert entries(4) == [], entries(4)


      # --- ssh from socket activation, and as a daemon: the baseline is green
      security = "systemd-analyze security --no-pager systemd-boot-check-no-failures.service health-ssh.service health-flag.service health-runtime.service health-forget@x.service"
      for node, activated in ((socket, True), (daemon, False)):
          node.start()
          node.wait_for_unit("health.target")
          assert (node.execute("systemctl is-active sshd.socket")[0] == 0) == activated
          assert (node.execute("systemctl is-active sshd.service")[0] == 0) != activated
          node.succeed("systemctl is-active health-runtime.timer")
          node.succeed("systemctl start health-ssh.service")
          node.succeed("systemctl is-active boot-complete.target || true")
          print(node.succeed("systemctl status health.target --no-pager"))
      # An instance of sshd@ that does not start: the template ignores how sshd exits, so it is not a failed unit.
      socket.succeed("systemctl start sshd@broken.service")
      socket.succeed("systemctl start systemd-boot-check-no-failures.service")
      print(socket.succeed(security))
      socket.shutdown()
      daemon.shutdown()

      # --- the first boot is healthy and gets blessed
      machine.start(allow_reboot=True)
      machine.wait_for_unit("multi-user.target")
      banners[0] = 1
      wait_for(lambda: count(f"BOOT-SETTLED {good1}") == 1, "the first boot to settle")
      machine.succeed("systemctl is-active health.target boot-complete.target systemd-bless-boot.service")
      assert generations() == [1], generations()
      assert blessed(1), entries(1)
      print(machine.succeed("systemd-analyze security --no-pager health-cleanup.service health-reboot.service"))

      # --- after the blessing the checks run on a timer: a failure is an alert, not a reboot
      boot_id = machine.succeed("cat /proc/sys/kernel/random/boot_id")
      assert alerts() == [], alerts()
      machine.succeed(f"touch {broken}")
      wait_for(lambda: len(alerts()) >= 2, "alerts")  # One per interval while it keeps failing
      assert set(alerts()) == {"health-runtime.service exit-code"}, alerts()
      machine.succeed(f"rm {broken}")
      time.sleep(15)  # Longer than an interval, for the run that passes
      seen = len(alerts())
      time.sleep(25)
      assert len(alerts()) == seen, "a check that passes again was reported"
      machine.fail("systemctl is-failed health-runtime.service systemd-boot-check-no-failures.service")
      assert machine.succeed("cat /proc/sys/kernel/random/boot_id") == boot_id, "a failing check rebooted the machine"

      # --- a healthy new generation is blessed, and the cleanup prunes to keepGenerations
      stage(good2)
      stage(good3)
      assert generations() == [1, 2, 3], generations()
      assert not blessed(3), entries(3)  # Armed, not tried yet
      machine.reboot()
      wait_for(lambda: count(f"BOOT-SETTLED {good3}") == 1, "the healthy generation to settle")
      attach()
      machine.succeed(f"test $(readlink -f /run/current-system) = {good3}")
      assert blessed(3), entries(3)
      assert generations() == [2, 3], generations()  # Generation 1 is pruned, and so is its boot entry
      assert entries(1) == [], entries(1)
      machine.succeed(f"test $(readlink -f {profile}) = {good3}")

      # --- a check that fails at once, and a check that does not finish in time
      fails_and_falls_back(bad_fast, "dependency")
      fails_and_falls_back(bad_slow, "timeout")

      # --- a blessed generation that is unhealthy stays up
      machine.succeed(f"touch {broken} && sync")
      starts = count(f"BOOT-START {good3}")
      machine.reboot()
      wait_for(lambda: count(f"BOOT-START {good3}") > starts, "the blessed generation to boot")
      attach()
      time.sleep(60)  # Longer than the grace period, with room for a reboot to happen
      assert count(f"BOOT-START {good3}") == starts + 1, "a blessed generation that fails its checks rebooted"
      machine.fail("systemctl is-active health.target boot-complete.target health-runtime.timer")
      machine.succeed(f"rm {broken} && sync")

      # --- a generation without a boot entry to fall back to stays up
      stage(bad_fast)
      machine.succeed(
          "cd /boot/loader/entries && for entry in $(grep --files-without-match 'version Generation 4 ' *.conf); do mv $entry ${"$"}{entry%.conf}+0-3.conf; done"
      )
      starts = count(f"BOOT-START {bad_fast}")
      machine.reboot()
      wait_for(lambda: count(f"BOOT-START {bad_fast}") > starts, "the generation to boot")
      attach()
      time.sleep(60)
      assert count(f"BOOT-START {bad_fast}") == starts + 1, "a generation without a fallback rebooted"
      assert "tries left" in machine.succeed("journalctl --unit health-reboot.service --no-pager --output cat")
      machine.succeed("systemctl is-failed health-reboot.service")
      machine.fail("systemctl is-active health.target")
    '';
}
