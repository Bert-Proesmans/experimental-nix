# RECOVERY after every host of a domain was down: nothing can answer, so type the recovery passphrase into the initrd of ONE
# host over ssh. That host boots and serves tang, and the others unlock themselves.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.proesmans.unlock;
  self = config.proesmans.hosts.${config.proesmans.host};

  peers = lib.filter (
    host: host.domain == self.domain && host.hostname != self.hostname && host.services ? tang
  ) (lib.attrValues config.proesmans.hosts);
  armed = lib.filter (host: host.tangThumbprint != null) peers;

  asksMdns = lib.any (host: lib.hasSuffix ".local" host.address) peers;

  # Adds the tang keyslot to every root volume, proves it opens the volume, and only then drops the clevis keyslots that
  # were there. $1 is the sss config as JSON, the recovery passphrase comes on stdin. The recovery passphrase slot is never touched.
  rebindVolumes = pkgs.writeShellApplication {
    name = "deploy-rebind-volumes";
    runtimeInputs = [
      pkgs.clevis
      pkgs.cryptsetup
      pkgs.coreutils
      pkgs.gnused
    ];
    text = ''
      slots() { clevis luks list -d "$1" | sed -n 's/^\([0-9]\+\):.*/\1/p'; }
      has() { local item; for item in "''${@:2}"; do [ "$item" = "$1" ] && return 0; done; return 1; }

      key=$(cat; printf x)
      key=''${key%x}
      if [ -z "$key" ]; then
        echo "deploy-rebind-volumes: empty key on stdin" >&2
        exit 1
      fi
      for d in ${lib.escapeShellArgs cfg.binding.devices}; do
        # Listing fails when the device has no clevis keyslot: no old slots.
        mapfile -t old < <(slots "$d" 2>/dev/null || true)
        printf %s "$key" | clevis luks bind -d "$d" -k - sss "$1"
        new=""
        for s in $(slots "$d"); do
          if ! has "$s" "''${old[@]}"; then
            new=$s
            break
          fi
        done
        if [ -z "$new" ]; then
          echo "deploy-rebind-volumes: no new clevis keyslot on $d" >&2
          exit 1
        fi
        # The new keyslot has to open the volume with the key from the tang servers alone, without anyone typing.
        if ! clevis luks pass -d "$d" -s "$new" | cryptsetup open --test-passphrase --key-file - "$d"; then
          printf %s "$key" | clevis luks unbind -d "$d" -s "$new" -f
          echo "deploy-rebind-volumes: the new keyslot $new does not open $d, removed it" >&2
          exit 1
        fi
        for s in "''${old[@]}"; do
          printf %s "$key" | clevis luks unbind -d "$d" -s "$s" -f
        done
      done
    '';
  };

  # The public halves of the initrd host keys, <type> <base64> per line, for discovered.json.
  initrdPublicKeys = pkgs.writeShellApplication {
    name = "deploy-initrd-public-keys";
    runtimeInputs = [
      pkgs.openssh
      pkgs.coreutils
    ];
    text = lib.concatMapStringsSep "\n" (
      key: ''ssh-keygen -y -f ${lib.escapeShellArg key.path} | cut -d " " -f 1,2''
    ) cfg.initrdSshHostKeys;
  };
in
{
  options.proesmans.unlock = {
    initrdSshHostKeys = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = map (
        key: key // { path = "/var/lib/initrd-ssh/${builtins.baseNameOf key.path}"; }
      ) config.services.openssh.hostKeys;
      defaultText = lib.literalMD "the entries of `services.openssh.hostKeys`, with their file below /var/lib/initrd-ssh";
      description = ''
        The private host keys of the SSH server in the initrd, entries like those of services.openssh.hostKeys (type,
        path, and optionally bits, comment, openSSHFormat). A path is on the machine that installs the boot loader. The keys
        are copied into the initrd on the unencrypted ESP, so they are public to whoever holds the disk: dedicated keys,
        never the ones of sshd. deploy.nu generates them before the install (nixos-anywhere --extra-files), with the
        ssh-keygen options that NixOS uses for services.openssh.hostKeys.
        The authorized keys are boot.initrd.network.ssh.authorizedKeys, set by the host.
      '';
    };
    volumeKeys = lib.mkOption {
      default = [ ];
      description = ''
        The keys of the volumes of this host. deploy.nu generates each key once into
        modules/personality/<host>/secrets/<name>.age (master recipients only) and uploads it with --disk-encryption-keys.
        An encrypted host has exactly one root key, added by this module: the recovery passphrase of its LUKS volumes, never
        stored on the host. Data keys open the other volumes once root is open.
      '';
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.strMatching "[A-Za-z0-9_-]+";
              description = "The name of the key, the file name of its age file.";
            };
            role = lib.mkOption {
              type = lib.types.enum [
                "root"
                "data"
              ];
              description = "root: opens the LUKS volumes of the root, typed in the initrd when no tang server answers. data: opens other volumes, and is stored on the encrypted root (rootPath).";
            };
            generate = lib.mkOption {
              type = lib.types.enum [
                "passphrase"
                "hex"
              ];
              description = "passphrase: random letters and digits, length is the number of characters. hex: random bytes as lowercase hex, length is the number of bytes (ZFS keyformat=hex takes 32).";
            };
            length = lib.mkOption {
              type = lib.types.ints.positive;
              description = "The characters of a passphrase, or the bytes of a hex key.";
            };
            installerPath = lib.mkOption {
              type = lib.types.str;
              example = "/tmp/zfs-key";
              description = "Where disko reads the key on the installer.";
            };
            rootPath = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "/var/lib/zfs-keys/data.key";
              description = "Where a data key lands on the encrypted root: its directory 0700, the file 0400.";
            };
          };
        }
      );
    };
    zfsPool = lib.mkOption {
      type = lib.types.str;
      default = "data";
      description = "The pool with the encrypted datasets. Its encryption root is <pool>/encrypted, created by the disko layout of the host.";
    };
    zfsDatasets = lib.mkOption {
      default = { };
      description = ''
        The datasets of this host that are shipped with `zfs send --raw`, by name below <pool>/encrypted. They are mounted
        by NixOS (the zfs-import service of the pool loads the key from the keylocation of
        <pool>/encrypted, a data key of volumeKeys), the disko layout of the host creates them.
        Whatever this host keeps in ZFS goes here, nothing else in the repository names a dataset.
      '';
      example = {
        logs.mountpoint = "/srv/logs";
      };
      type = lib.types.attrsOf (
        lib.types.submodule {
          options.mountpoint = lib.mkOption { type = lib.types.str; };
        }
      );
    };
    # The clevis binding lives in the LUKS header, not in the NixOS config: maintainers/deploy.nu writes it from this data.
    binding = lib.mkOption {
      readOnly = true;
      description = "What deploy.nu binds to the volumes of this host, as data: the clevis sss config (null while no peer is armed), the LUKS devices and the peers.";
      default = {
        devices = lib.sort lib.lessThan (
          lib.mapAttrsToList (_: luks: luks.device) config.boot.initrd.luks.devices
        );
        sss =
          if armed == [ ] then
            null
          else
            {
              t = 1;
              pins.tang = map (host: {
                url = host.services.tang.uri;
                thp = host.tangThumbprint;
              }) armed;
            };
        peers = map (host: host.hostname) peers;
        unarmed = map (host: host.hostname) (lib.filter (host: host.tangThumbprint == null) peers);
      };
    };
  };

  # mDNS in the initrd, so it can look up peers by their .local name and answer for its own: the recovery shell is then
  # <host>.local. Same trick as default.nix.
  options.boot.initrd.systemd.network.networks = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.networkConfig = lib.mkIf (self.encrypted && cfg.mdns) { MulticastDNS = true; };
      }
    );
  };

  config = lib.mkMerge [
    { proesmans.unlock.mdns = lib.mkIf asksMdns true; }

    (lib.mkIf (cfg.zfsDatasets != { }) {
      fileSystems = lib.mapAttrs' (
        name: dataset:
        lib.nameValuePair dataset.mountpoint {
          device = "${cfg.zfsPool}/encrypted/${name}";
          fsType = "zfs";
        }
      ) cfg.zfsDatasets;
    })

    {
      assertions = [
        {
          assertion = lib.allUnique (map (key: key.name) cfg.volumeKeys);
          message = "proesmans.unlock.volumeKeys: ${self.hostname} names a key twice.";
        }
        {
          assertion = lib.length (lib.filter (key: key.role == "root") cfg.volumeKeys) == (if self.encrypted then 1 else 0);
          message = "proesmans.unlock.volumeKeys: ${self.hostname} needs exactly one root key when it is encrypted, and none otherwise.";
        }
        {
          assertion = self.encrypted || cfg.volumeKeys == [ ];
          message = "proesmans.unlock.volumeKeys: ${self.hostname} is not encrypted, but data keys live on the encrypted root.";
        }
        {
          assertion = lib.all (key: key.role != "root" || key.rootPath == null) cfg.volumeKeys;
          message = "proesmans.unlock.volumeKeys: a root key of ${self.hostname} is never stored on the host, it has no rootPath.";
        }
      ];
    }

    (lib.mkIf self.encrypted {
      # The same path as passwordFile in luks.nix.
      proesmans.unlock.volumeKeys = [
        {
          name = "luks-recovery";
          role = "root";
          generate = "passphrase";
          length = 44;
          installerPath = "/tmp/luks-recovery.key";
        }
      ];

      # The programs deploy.nu runs as root, through sudo as deploy-user.
      proesmans.deployUser.helpers = [
        rebindVolumes
        initrdPublicKeys
      ];

      assertions = [
        {
          assertion = self.services ? initrd-ssh;
          message = "proesmans.unlock: ${self.hostname} needs a services.initrd-ssh fact, the port of the recovery shell in the initrd.";
        }
        {
          assertion = config.boot.initrd.luks.devices != { };
          message = "proesmans.unlock: ${self.hostname} is encrypted but its disk layout has no LUKS volume (modules/unlock/luks.nix).";
        }
      ];

      boot.initrd.clevisLuksAskpass = {
        enable = true;
        useTang = true;
      };

      # The initrd network comes from networking.* (DHCP on the hosts, static addresses where set), plus the shell that takes
      # the recovery passphrase. A peer is reached by the uri of its tang fact, which uses its `address` fact. The initrd
      # runs systemd-resolved, and curl asks it:
      #   - DNS name: resolved through the DNS server that DHCP hands out (like the resolver of an OCI VCN).
      #   - mDNS name (<host>.local): resolved on the link, mDNS is on in the initrd for that (above).
      #   - IP address: needs no lookup.
      # /etc/hosts is never read in the initrd.
      # GOTCHA; an mDNS answer that goes through resolved loses the interface of a link-local (fe80::) address, so connecting
      # to it fails. curl then tries the other addresses of the answer: the peer needs an IPv4 or a routable IPv6 address.
      boot.initrd.network = {
        enable = true;
        ssh = lib.mkIf (self.services ? initrd-ssh) {
          enable = true;
          port = self.services.initrd-ssh.port;
          hostKeys = map (key: key.path) cfg.initrdSshHostKeys;
        };
      };

      # Waiting for an unlock never ends on purpose: no peer up and nobody typing is a state to sit in, not to fail. Nothing
      # here sets a timeout: crypttab has timeout=0 and tries=0 (luks.nix), and boot.initrd.luks.timeout (which powers off) stays unset.
    })
  ];
}
