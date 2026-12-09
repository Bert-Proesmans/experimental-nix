{ config, lib, ... }:
let
  sshd = config.services.openssh;
  target =
    # NOTE; Without listenAddresses sshd listens on every local address, loopback included.
    if sshd.listenAddresses == [ ] then
      {
        addr = "127.0.0.1";
        port = null; # Falls back to services.openssh.ports
      }
    else
      lib.head sshd.listenAddresses;
  # NOTE; An IPv6 listen address is written in brackets ("[::1]"), ssh-keyscan wants it bare.
  addr = lib.removePrefix "[" (lib.removeSuffix "]" target.addr);
in
{
  proesmans.health.checks.ssh = lib.mkIf sshd.enable {
    # NOTE; With startWhenNeeded the socket must be up: the keyscan connection itself starts the sshd@ instance.
    requisite = [
      (
        if sshd.startWhenNeeded then config.systemd.sockets.sshd.name else config.systemd.services.sshd.name
      )
    ];
    # NOTE; ssh-keyscan has no long-form flags.
    command = [
      (lib.getExe' sshd.package "ssh-keyscan")
      "-T" # Connection timeout
      "5" # seconds
      "-p" # Port
      (toString (if target.port != null then target.port else lib.head sshd.ports))
      addr
    ];
    serviceConfig = {
      PrivateNetwork = false;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
    };
  };
}
