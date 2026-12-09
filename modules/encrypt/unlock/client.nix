{
  config,
  lib,
  pkgs,
  proesmansLib,
  ...
}:
let
  cfg = config.proesmans.encrypt.unlock;
  self = config.proesmans.facts.self;

  peers = lib.filter (
    host: host.domain == self.domain && host.hostname != self.hostname && host.services ? tang
  ) (lib.attrValues config.proesmans.facts.hosts);
  armed = lib.filter (host: host.tangThumbprint != null) peers;

  asksMdns = lib.any (host: lib.hasSuffix ".local" host.services.tang.host) peers;

  rebindVolumes = pkgs.writeNushellApplication {
    name = "deploy-rebind-volumes";
    runtimeInputs = [
      pkgs.clevis
      pkgs.cryptsetup
      pkgs.coreutils # cat
    ];
    runtimeEnv.LUKS_DEVICES = builtins.toJSON cfg.binding.devices;
    text = builtins.readFile ./rebind-volumes.nu;
  };
in
{
  options.proesmans.encrypt.unlock = {
    threshold = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = ''
        How many tang servers of the domain must answer before the keys volume opens: `t` of the clevis sss pin. 1 keeps
        a host bootable while a single peer is up; more makes a stolen host plus one peer not enough.
        At most the number of peers with a tang fact. While fewer peers are armed, the volumes keep the recovery key only.
      '';
    };

    # NOTE; The clevis binding lives in the LUKS header, not in the NixOS config: maintainers/deploy.nu writes it from this data.
    binding = lib.mkOption {
      readOnly = true;
      description = ''
        The clevis binding of the volumes: the sss config (null while fewer peers than threshold are armed), the LUKS
        devices and the peers. sss is the Shamir Secret Sharing pin of clevis: one share per tang server of an armed peer,
        any `threshold` of them unlock.
      '';
      default = {
        devices = [ config.boot.initrd.luks.devices.keys.device ];
        sss =
          if lib.length armed < cfg.threshold then
            null
          else
            {
              t = cfg.threshold;
              pins.tang = map (host: {
                url = proesmansLib.uri host.services.tang;
                thp = host.tangThumbprint;
              }) armed;
            };
        peers = map (host: host.hostname) peers;
        unarmed = map (host: host.hostname) (lib.filter (host: host.tangThumbprint == null) peers);
      };
    };
  };

  # mDNS in the initrd: it resolves peers by their .local name.
  #
  # SEEALSO; ./default.nix, which uses the same trick for the booted system.
  options.boot.initrd.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.networkConfig = lib.mkIf (self.encrypted && asksMdns) { MulticastDNS = true; };
      }
    );
  };

  config = lib.mkIf self.encrypted {
    assertions = [
      {
        assertion = peers == [ ] || cfg.threshold <= lib.length peers;
        message = "proesmans.encrypt.unlock.threshold: ${self.hostname} needs ${toString cfg.threshold} tang servers to unlock, but its domain ${self.domain} has ${toString (lib.length peers)}.";
      }
    ];
    warnings =
      lib.optional (peers == [ ])
        "proesmans.encrypt.unlock: no other host of the domain ${self.domain} serves tang, so ${self.hostname} unlocks only with the recovery passphrase on its console.";

    # NOTE; The initrd takes resolved.conf from the booted system (./default.nix), and the rebind on the running host asks
    # the tang servers by their .local name as well.
    proesmans.encrypt.unlock.mdns = lib.mkIf asksMdns true;

    proesmans.deploy.helpers = [ rebindVolumes ];

    boot.initrd.clevisLuksAskpass = {
      enable = true;
      useTang = true;
    };

    # NOTE; The initrd network is copied from the host config networking.*
    boot.initrd.network.enable = true;
  };
}
