{
  config,
  lib,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ../encrypt/layout.nix
  ];

  # TODO; Enable when the webhooks exist, then store them for every OCI host using;
  # maintainers/deploy.nu edit-secret <host> discord-alert-webhook
  # maintainers/deploy.nu edit-secret <host> discord-log-webhook
  #
  # proesmans.services.notify.enable = true;

  # WARN; Assumes UEFI boot: always on A1, but the image of an E2.1.Micro must have it selected.
  boot.loader.systemd-boot.enable = true;
  # NOTE; Every update of the kernel or initrd adds a copy to the ESP. Once the ESP is full, updates fail.
  # 8 entries would leave ~140 MB of the 1 GiB, by an estimate: the initrd of gale is not measured.
  boot.loader.systemd-boot.configurationLimit = 7; # Boot entries
  boot.loader.systemd-boot.netbootxyz.enable = true; # Installers over the network, 1 MB on the ESP
  boot.loader.efi.canTouchEfiVariables = false;
  # The VNC and serial consoles of OCI. The last one is /dev/console.
  boot.kernelParams = [
    "console=tty1"
    "console=${if config.nixpkgs.hostPlatform.isAarch64 then "ttyAMA0" else "ttyS0"},115200"
  ];

  # The NTP server of OCI.
  networking.timeServers = [ "169.254.169.254" ];

  # The host gets its address from Oracle over DHCP, the services get theirs here.
  systemd.network.networks."99-ethernet-default-dhcp" =
    let
      serviceAddresses = lib.pipe config.proesmans.facts.self.services [
        (lib.filterAttrs (_: service: service.ipv6 != null))
        (lib.mapAttrsToList (_: service: service.ipv6))
        (lib.unique)
      ];
    in
    {
      # NOTE; An IPv6 address alone reaches network-online.target, before DHCPv4 answers.
      linkConfig.RequiredFamilyForOnline = "ipv4";

      addresses = map (ipv6: {
        # ERROR; Must be /64 because networkd otherwise overwrites PreferredLifetime.
        # Oracle also hands out an address assigned on its own over DHCPv6, as /128.
        Address = "${ipv6}/64";
        PreferredLifetime = 0; # Outgoing connections use the address of the host
      }) serviceAddresses;
    };

  # The only swap: this layout has no swap partition.
  zramSwap.enable = true;
  # NOTE; Pages in zram have no locality: the default of reading 8 pages per swap fault only pollutes the swap cache.
  boot.kernel.sysctl."vm.page-cluster" = 0; # 2^0 = 1 page per swap fault

  # WARN; Assumes a paravirtualized SCSI boot volume, the only disk.
  disko.devices.disk.main.device = "/dev/sda";

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.11";
}
