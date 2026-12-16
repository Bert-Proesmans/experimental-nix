{
  config,
  lib,
  pkgs,
  ...
}:
{
  ## Hyper-V guests
  #
  # NOTE; The hotadd rule of virtualisation.hypervGuest writes to every memory block and CPU on every boot. The kernel
  # already onlined the memory blocks at boot, and it answers a write of "online" to an online block with EINVAL, so udev
  # logs a warning per block. This rule only onlines what is still offline.
  #
  # WARN; Assumes nixpkgs ships its rule under this file name. Same name, added last (mkAfter): when the udev rules are
  # assembled, this file overwrites the nixpkgs one.
  # SEEALSO; nixos/modules/virtualisation/hyperv-guest.nix in nixpkgs
  services.udev.packages = lib.mkIf config.virtualisation.hypervGuest.enable (
    lib.mkAfter [
      (pkgs.writeTextFile {
        name = "hyperv-cpu-and-memory-hotadd-udev-rules";
        destination = "/etc/udev/rules.d/99-hyperv-cpu-and-memory-hotadd.rules";
        text = ''
          # Memory hotadd
          SUBSYSTEM=="memory", ACTION=="add", DEVPATH=="/devices/system/memory/memory[0-9]*", ATTR{state}=="offline", ATTR{state}="online"

          # CPU hotadd
          SUBSYSTEM=="cpu", ACTION=="add", DEVPATH=="/devices/system/cpu/cpu[0-9]*", ATTR{online}=="0", ATTR{online}="1"
        '';
      })
    ]
  );
}
