# Imported by the facts.nix of every OCI host.
#
# WARN; Oracle reserves the first and last block of the subnet: number each host from 1 to fffe, once.
# REF; https://docs.oracle.com/en-us/iaas/Content/Network/Concepts/ipv6.htm
{ number }:
{ name, ... }:
let
  # OCI names an instance <hostname>.<subnet label>.<vcn label>.oraclevcn.com.
  # NOTE; Give the instance the name of its personality folder as hostname.
  domain = "default.omega.oraclevcn.com";
  host = "${name}.${domain}";
  subnet = "2603:c022:c006:dc00";
in
{
  inherit domain;
  encrypted = true;
  ipv6Prefix = "${subnet}:${number}";

  services.ssh = {
    port = 22;
    scheme = "ssh";
    inherit host;
  };

  # Every host of a domain is a tang server for the others.
  services.tang = {
    port = 7654;
    # The subnet of the VCN.
    allow = [ "10.0.84.0/24" ];
    scheme = "http";
    inherit host;
  };
}
