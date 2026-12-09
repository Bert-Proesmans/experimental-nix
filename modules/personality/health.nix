{ config, lib, ... }:
let
  sshd = config.services.openssh;
  target =
    if sshd.listenAddresses == [ ] then
      {
        addr = "127.0.0.1";
        port = null;
      }
    else
      lib.head sshd.listenAddresses;
in
{
  # With startWhenNeeded the socket must be up: the keyscan connection itself starts the sshd@ instance.
  proesmans.health.checks.ssh = lib.mkIf sshd.enable {
    requisite = [ (if sshd.startWhenNeeded then "sshd.socket" else "sshd.service") ];
    command = [
      (lib.getExe' sshd.package "ssh-keyscan")
      "-T"
      "5"
      "-p"
      (toString (if target.port != null then target.port else lib.head sshd.ports))
      target.addr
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
