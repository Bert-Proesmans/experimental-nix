{ inputs, pkgs, ... }:
{
  # The Remote-SSH extension downloads a server with its own node binary into ~/.vscode-server; that binary expects a FHS
  # system. A user service (auto-fix-vscode-server) patches every new download.
  imports = [ (inputs.nixos-vscode-server + "/modules/vscode-server") ];

  services.vscode-server.enable = true;

  # Nix development from the editor: the Nix IDE extension formats with nixfmt and asks nil for completion and diagnostics.
  environment.systemPackages = [
    pkgs.nixfmt
    pkgs.nil
  ];
}
