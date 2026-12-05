# sops-nix whose age identity is sealed to the TPM of the machine, instead of lying around as a plaintext file.
# OPT-IN: not imported by ../default.nix. A host imports this file and sets `secrets.tpmSealedAgeKey.enable`.
# Needs `inputs.sops-nix` in the module arguments (specialArgs), as `inputs` in the hosts.
#
# DATA FLOW
#   age secret key --(seal-sops-age-key, once per machine)--> /var/lib/sops-nix/age-key.cred   sealed to the TPM
#     LoadCredentialEncrypted=sops-age-key:<file>         systemd decrypts it when it starts
#   sops-install-secrets.service          sees the key as $CREDENTIALS_DIRECTORY/sops-age-key, a private ramfs of the unit
#     | decrypts sops files with it       (sops.age.keyFile points there; the manifest is built at evaluation time)
#   /run/secrets/<name>                   what the secrets of the configuration say about owner and mode
#     | LoadCredential=<name>:${config.sops.secrets.<name>.path}   in the unit that uses the secret
#   consumer
#
# The plaintext key is never on a disk. It is in memory (tmpfs) of the unit that installs the secrets, and of whoever pipes
# it to the seal script; see ExecStartPost below for what is left of it after the installer. The unit is one of sops-nix' own (`sops.useSystemdActivation`): it runs before sysinit.target, so
# units with default dependencies start after the secrets are in place. Secrets that are `neededForUsers` are installed
# earlier, in the initrd, and are not supported.
#
# THREAT MODEL
# Protected: a copy of the disk image or of a backup of it (a copied VHDX): the sealed file only decrypts on the TPM that
# sealed it, and the sops files are useless without the key.
# NOT protected: root on the running machine (it asks systemd, which asks the TPM, the same way), and whoever administers
# the hypervisor (it can read the memory of the guest and owns the vTPM state). Sealing is without PCRs, the default of
# systemd-creds: a new kernel or boot configuration does not lose the key, and the TPM identity is all there is.
#
# WITHOUT A TPM (absent, replaced, a copied or restored VM) the credential cannot be loaded. sops-install-secrets.service
# fails, nothing is installed, and the units that use a secret fail on their own LoadCredential= (or never start when they
# Require= the installer). The installer is ordered after tpm2.target and does not pull it in (systemd.special(7)): the
# target is there when the firmware or udev found a TPM, so the installer waits for the TPM when there is one and fails
# at once when there is not. There is no recovery in here: seal again from the source of truth.
#
# HYPER-V: a vTPM on an existing Generation 2 VM, from an elevated PowerShell on the Hyper-V host (Microsoft docs, "Enable
# or disable the virtual TPM"):
#   Stop-VM -Name X
#   Set-VMKeyProtector -VMName X -NewLocalKeyProtector
#   Enable-VMTPM -VMName X
#   Start-VM -Name X
# WARNING: the vTPM state is encrypted with certificates that are local to that Hyper-V host. The VM does not start on
# another host without them, and what was sealed is lost: seal again, from the source of truth of the age key.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.secrets.tpmSealedAgeKey;

  # The name that is sealed into the credential, and that the unit asks for. systemd-creds authenticates the name together
  # with the data: a credential sealed under another name (the default is the name of the file) is refused when the unit
  # loads it under this one. This is what keeps a sealed file from being swapped in for another credential.
  credentialName = "sops-age-key";

  seal = pkgs.writeNushellApplication {
    name = "seal-sops-age-key";
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
    ];
    runtimeEnv = {
      SEAL_CREDENTIAL_NAME = credentialName;
      SEAL_CREDENTIAL_FILE = cfg.credentialFile;
    };
    text = builtins.readFile ./seal.nu;
  };
in
{
  imports = [ (inputs.sops-nix + "/modules/sops") ];

  options.secrets.tpmSealedAgeKey = {
    enable = lib.mkEnableOption "sops-nix with an age identity that is sealed to the TPM";

    credentialFile = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/sops-nix/age-key.cred";
      readOnly = true;
      description = "Where the sealed credential lives. It is not secret: it is useless without this machine's TPM.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.all (secret: !secret.neededForUsers) (lib.attrValues config.sops.secrets);
        message = "secrets.tpmSealedAgeKey: secrets that are neededForUsers are installed in the initrd, before the credential can be loaded.";
      }
    ];

    environment.systemPackages = [ seal ];
    systemd.tmpfiles.rules = [ "d ${builtins.dirOf cfg.credentialFile} 0700 root root -" ];

    # The unit of sops-nix, which sops-nix does not enable by default (as an activation script, the key would have to be a
    # plain file that exists by then).
    sops.useSystemdActivation = true;
    # Only the sealed identity: not the ssh host key that sops-nix would derive one from.
    sops.age.sshKeyPaths = lib.mkForce [ ];
    sops.age.keyFile = "/run/credentials/sops-install-secrets.service/${credentialName}";

    systemd.services.sops-install-secrets = {
      # The credential is decrypted when the unit is started: after the TPM device is up. Wants= would make a machine
      # without a TPM wait minutes for a device that never comes.
      after = [ "tpm2.target" ];
      unitConfig.RequiresMountsFor = [ cfg.credentialFile ];
      serviceConfig = {
        LoadCredentialEncrypted = "${credentialName}:${cfg.credentialFile}";
        # sops-install-secrets copies the identity into a plain file of its own (also with keyFile set), and leaves it.
        # It is in /run, not on a disk, but there is no reason for it to outlive the decryption. The directory is fixed in
        # sops-nix' manifest-for.nix (secretsMountPoint), and the test fails when that moves.
        ExecStartPost = [ "${pkgs.coreutils}/bin/rm --force /run/secrets.d/age-keys.txt" ];
      };
    };
  };
}
