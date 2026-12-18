{ config, lib, ... }:
let
  self = config.proesmans.facts.self;
in
{
  # NOTE; Not the live image (deploy = "none"). Installing a host needs modules of disks and filesystems.
  security.lockKernelModules = lib.mkIf (self.deploy != "none") true;
}
