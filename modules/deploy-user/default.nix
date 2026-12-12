{ config, lib, ... }:
let
  cfg = config.proesmans.deployUser;
  self = config.proesmans.hosts.${config.proesmans.host};
in
{
  options.proesmans.deployUser.helpers = lib.mkOption {
    type = lib.types.listOf lib.types.package;
    default = [ ];
    description = ''
      Root-owned programs that deploy-user may run with sudo, as /run/current-system/sw/bin/<meta.mainProgram>.
    '';
  };

  config = lib.mkMerge [
    {
      # Not gated on deploy: the installer chroot runs the helpers from the installed profile.
      environment.systemPackages = cfg.helpers;
    }
    (lib.mkIf (self.deploy != "none") {
      users.users.deploy-user = {
        isNormalUser = true;
        description = "maintainers/deploy.nu";
        hashedPassword = "!";
        openssh.authorizedKeys.keys = map (key: "restrict ${key}") config.users.users.bert-proesmans.openssh.authorizedKeys.keys;
      };

      security.sudo-rs.extraRules = [
        {
          users = [ "deploy-user" ];
          runAs = "root";
          commands = map (helper: {
            command = "/run/current-system/sw/bin/${helper.meta.mainProgram}";
            options = [ "NOPASSWD" ];
          }) cfg.helpers;
        }
      ];
    })
  ];
}
