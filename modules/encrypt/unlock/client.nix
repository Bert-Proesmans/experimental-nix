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

  rebindVolumes = pkgs.writeNushellApplication {
    name = "deploy-rebind-volumes";
    runtimeInputs = [
      pkgs.clevis
      pkgs.coreutils # cat
      pkgs.cryptsetup
      pkgs.curl # for clevis, whose package leaves it out
      pkgs.gawk # awk, for clevis, whose package leaves it out
    ];
    runtimeEnv.LUKS_DEVICE = config.boot.initrd.luks.devices.keys.device;
    text = builtins.readFile ./rebind-volumes.nu;
  };
in
{
  options.proesmans.encrypt.unlock = {
    threshold = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = ''
        How many tang servers must answer to open the keys volume (`t` of the clevis sss pin, Shamir Secret Sharing), at
        most the number of peers with a tang fact. 1 boots while one peer is up; more means a stolen host plus one peer
        cannot unlock.
      '';
    };

    # NOTE; The clevis binding lives in the LUKS header, not in the NixOS config: maintainers/deploy.nu writes it from this data.
    binding = lib.mkOption {
      readOnly = true;
      description = ''
        What deploy.nu binds the keys volume to: `sss`, the clevis sss pin with one tang share per armed peer, null
        while fewer than `threshold` peers are armed; `unarmed`, the peers without a thumbprint.
      '';
      default = {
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
        unarmed = map (host: host.hostname) (lib.filter (host: host.tangThumbprint == null) peers);
      };
    };
  };

  config = lib.mkIf self.encrypted {
    assertions = [
      {
        assertion = peers == [ ] || cfg.threshold <= lib.length peers;
        message = "proesmans.encrypt.unlock.threshold: ${self.hostname} needs ${toString cfg.threshold} tang servers to unlock, but has ${toString (lib.length peers)}.";
      }
    ];
    warnings =
      lib.optional (peers == [ ])
        "proesmans.encrypt.unlock: no other host serves tang to ${self.hostname}, so it unlocks only with the recovery passphrase on its console.";

    proesmans.deploy.helpers = [ rebindVolumes ];

    boot.initrd.clevisLuksAskpass = {
      enable = true;
      useTang = true;
    };

    # NOTE; The initrd network is copied from the host config networking.*
    boot.initrd.network.enable = true;
  };
}
