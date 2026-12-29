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
  gateHost = config.proesmans.facts.hosts.${cfg.gate};
  armed = lib.filter (host: host.tangThumbprint != null) peers;

  report = pkgs.writeShellApplication {
    name = "unlock-report";
    runtimeInputs = [
      pkgs.coreutils # tr
      pkgs.curl
      pkgs.gnused
      pkgs.openssh # ssh-keygen
    ];
    text = builtins.readFile ./report.sh;
  };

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

    gate = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "toot";
      description = ''
        The host that opens the keys volume of this host after an approval on Discord (./gate.nix).
        This value can be null if the tang servers of its domain open it.
      '';
    };

    # NOTE; The clevis binding lives in the LUKS header, not in the NixOS config: maintainers/deploy.nu writes it from this data.
    binding = lib.mkOption {
      readOnly = true;
      description = ''
        What deploy.nu binds the keys volume to: `sss`, the clevis sss pin with one tang share per armed peer, null
        while fewer than `threshold` peers are armed; `unarmed`, the peers without a thumbprint; `gate`, the host and the
        url of the gate, null without one.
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
        # NOTE; Without the thumbprint: strangers who know it can make the gate send messages, and this repository is
        # public. deploy.nu asks the gate for it.
        gate =
          if cfg.gate == null then
            null
          else
            {
              host = cfg.gate;
              url = proesmansLib.uri gateHost.services.unlock-gate;
            };
      };
    };
  };

  config = lib.mkIf self.encrypted {
    assertions = [
      {
        assertion = peers == [ ] || cfg.threshold <= lib.length peers;
        message = "proesmans.encrypt.unlock.threshold: ${self.hostname} needs ${toString cfg.threshold} tang servers to unlock, but has ${toString (lib.length peers)}.";
      }
      {
        assertion = cfg.gate == null || gateHost.services ? unlock-gate;
        message = "proesmans.encrypt.unlock.gate: ${self.hostname} unlocks through ${toString cfg.gate}, whose facts have no service unlock-gate.";
      }
      {
        assertion = cfg.gate == null || peers == [ ];
        message = "proesmans.encrypt.unlock.gate: ${self.hostname} unlocks through ${toString cfg.gate}, and has tang servers in its domain. Use one of the two.";
      }
    ];
    warnings =
      lib.optional (peers == [ ] && cfg.gate == null)
        "proesmans.encrypt.unlock: no other host serves tang to ${self.hostname} and it has no gate, so it unlocks only with the recovery passphrase on its console.";

    proesmans.deploy.helpers = [ rebindVolumes ];

    boot.initrd.clevisLuksAskpass = {
      enable = true;
      useTang = true;
    };

    # NOTE; The initrd network is copied from the host config networking.*
    boot.initrd.network.enable = true;

    # ERROR; When the network comes up late, resolved sticks to its public fallback servers and ignores the one from
    # DHCP!
    # SEEALSO; Domains in modules/personality/common.nix
    services.resolved.settings.Resolve.FallbackDNS = lib.mkIf (cfg.gate != null) "";

    # NOTE; The host key that signs lies on an encrypted disk, so a locked host cannot report.
    systemd.services.unlock-presence = lib.mkIf (cfg.gate != null) {
      description = "Report to the unlock gate";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      # A shutdown stops this service before the network and the resolver.
      after = [
        "network-online.target"
        "nss-lookup.target"
        config.systemd.services.systemd-resolved.name
      ];
      environment = {
        GATE = cfg.binding.gate.url;
        HOST = config.proesmans.facts.hostName;
        INTERVAL = "120"; # seconds
      };
      path = [ report ];
      enableStrictShellChecks = true;
      script = ''
        # Say goodbye from within the loop.
        # ERROR; ExecStop runs next to the loop, so a late report could undo the goodbye.
        # ERROR; ExecStopPost runs after the loop, but systemd gives it no credentials.
        trap 'unlock-report bye || true; exit 0' TERM
        while true; do
          unlock-report seen || true
          # The trap interrupts wait, but not a sleep in the foreground.
          sleep "$INTERVAL" &
          wait $!
        done
      '';
      serviceConfig = {
        DynamicUser = true;
        LoadCredential = "host-key:${
          (lib.findFirst (key: key.type == "ed25519") null config.services.openssh.hostKeys).path
        }";
        # ERROR; The default kill mode sometimes also kills the report that says goodbye!
        KillMode = "mixed";
        Restart = "always";
        TimeoutStopSec = 15;
      };
    };
  };
}
