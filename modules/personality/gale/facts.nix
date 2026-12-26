let
  host = "gale.sn0000.vcn0000.oraclevcn.com";
in
{
  # TODO; Fill in the real subnet and VCN labels of the tenancy. OCI names an instance
  # <hostname>.<subnet label>.<vcn label>.oraclevcn.com, with this folder name as hostname.
  domain = "sn0000.vcn0000.oraclevcn.com";
  encrypted = true;

  # TODO; Fill in once gale has joined the tailnet, using;
  # tailscale ip --4
  # Until then buddy has no sink for the backups of gale.
  tailscaleAddress = null;

  services.ssh = {
    port = 22;
    scheme = "ssh";
    inherit host;
  };

  # Every host of a domain is a tang server for the others.
  services.tang = {
    port = 7654;
    # TODO; Fill in the CIDR of the VCN subnet.
    allow = [
      "10.0.0.0/16"
      "fe80::/10" # IPv6 link-local
    ];
    scheme = "http";
    inherit host;
  };

  # Nginx serves the pictures to the internet, tls-termination.nix.
  # WARN; The security list of the VCN filters in front of the host: open both ports there too.
  services.http = {
    port = 80;
    scheme = "http";
    host = "pictures.proesmans.eu";
  };
  services.https = {
    port = 443;
    scheme = "https";
    host = "pictures.proesmans.eu";
  };
}
