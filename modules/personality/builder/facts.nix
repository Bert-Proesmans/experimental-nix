let
  host = "builder.alpha.proesmans.eu";
in
{
  domain = "alpha.proesmans.eu";
  deploy = "push";
  # The credentials of builder are sealed to it (Hyper-V vTPM).
  tpm = true;
  # No LUKS in filesystems.nix.
  encrypted = false;

  services.ssh = {
    port = 22;
    mdns = "_ssh._tcp";
    scheme = "ssh";
    inherit host;
  };
}
