{
  config,
  lib,
  pkgs,
  ...
}:
let
  # WARN; Only this one library: LD_LIBRARY_PATH is security sensitive and must not shadow any other library of a program.
  nssResolve = pkgs.runCommand "nss-resolve" { } ''
    mkdir --parents $out/lib
    ln --symbolic ${config.systemd.package}/lib/libnss_resolve.so.2 $out/lib/
  '';
  nssResolveLibDir = "${nssResolve}/lib";
  active =
    config.services.resolved.enable && config.services.nscd.enable && config.services.nscd.enableNsncd;

  optedIn = lib.filterAttrs (_: service: service.resolveLinkLocal) config.systemd.services;
  # NOTE; RestrictAddressFamilies= is an allow-list, a deny-list when it starts with "~", and no restriction when empty.
  allowsUnix =
    service:
    let
      families = lib.filter (family: family != "") (
        lib.concatMap (lib.splitString " ") (lib.toList service.serviceConfig.RestrictAddressFamilies)
      );
    in
    if families == [ ] then
      true
    else if lib.hasPrefix "~" (lib.head families) then
      !lib.elem "AF_UNIX" (map (lib.removePrefix "~") families)
    else
      lib.elem "AF_UNIX" families;
in
{
  options.systemd.services = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (service: {
        options.resolveLinkLocal = lib.mkEnableOption ''
          reaching `<host>.local` by its fe80:: address from inside this service's sandbox. Services without a sandbox
          can do this already. A sandboxed service without this option can't find such a host at all'';
        config = lib.mkIf service.config.resolveLinkLocal {
          # NOTE; A chroot only holds the closure of the unit itself; LD_LIBRARY_PATH comes from DefaultEnvironment.
          confinement.packages = lib.mkIf service.config.confinement.enable [ nssResolve ];
          serviceConfig.BindReadOnlyPaths = [
            # The plugin asks resolved over this socket. "-": the service also starts while resolved is down.
            "-/run/systemd/resolve/io.systemd.Resolve"
            "/etc/nsswitch.conf"
          ];
        };
      })
    );
  };

  config = lib.mkMerge [
    {
      assertions = lib.concatLists (
        lib.mapAttrsToList (name: service: [
          {
            assertion = active;
            message = "systemd.services.${name}.resolveLinkLocal needs services.resolved and nsncd (services.nscd.enableNsncd)";
          }
          {
            assertion = !(service.environment ? LD_LIBRARY_PATH);
            message = "systemd.services.${name}.resolveLinkLocal: environment.LD_LIBRARY_PATH replaces the one that holds the lookup plugin";
          }
          {
            assertion = !(service.serviceConfig ? RestrictAddressFamilies) || allowsUnix service;
            message = "systemd.services.${name}.resolveLinkLocal: RestrictAddressFamilies= must allow AF_UNIX, the plugin talks to resolved over a unix socket";
          }
        ]) optedIn
      );
    }

    (lib.mkIf active {
      # ERROR; NixOS programs normally ask nscd for an address, and nscd cannot say which network interface a link-local
      # address (fe80::) belongs to. Without it, connecting fails with "Invalid argument". mDNS often answers with
      # exactly such an address.
      # REF; https://github.com/twosigma/nsncd/issues/157
      # REF; https://github.com/systemd/systemd/issues/19003
      #
      # NOTE; The fix: nscd refuses host lookups (this only works with nsncd, the NixOS default). glibc then falls back to
      # nsswitch.conf and loads systemd-resolved's plugin (libnss_resolve.so.2) in the program itself, which keeps the
      # interface. Programs that cannot load it (setuid, sandboxed) use the resolved DNS stub: fine for everything but fe80::.
      #
      # ERROR; Only a lookup for any address family (ssh, curl, most programs) keeps the interface. An IPv6-only lookup
      # (eg `ssh -6`) uses an answer format that has no interface field.
      # REF; glibc nss/getaddrinfo.c "gethostbyname4_r ... is thus only suitable for PF_UNSPEC"
      systemd.services.nscd.environment.NSNCD_IGNORE_HOSTS = "true";
      # Login sessions (through PAM).
      environment.sessionVariables.LD_LIBRARY_PATH = [ nssResolveLibDir ];
      # NOTE; Reaches all system and user units, transient ones (systemd-run) too. systemd.globalEnvironment only reaches the
      # units that NixOS writes.
      systemd.settings.Manager.DefaultEnvironment = "LD_LIBRARY_PATH=${nssResolveLibDir}";
      systemd.user.settings.Manager.DefaultEnvironment = "LD_LIBRARY_PATH=${nssResolveLibDir}";
    })
  ];
}
