# What every host gets: user account, Home Manager, shell, locale, Nix
# settings and the basic command-line tools.
{
  imports = [
    ../modules/configuration-revision.nix
    ../modules/home-manager-user.nix
    ../modules/keyboard.nix
    ../modules/locale-de.nix
    ../modules/nix-index.nix
    ../modules/nix-settings.nix
    ../modules/nixos-tools
    ../modules/packages/btop.nix
    ../modules/packages/eza.nix
    ../modules/packages/fzf.nix
    ../modules/packages/git.nix
    ../modules/packages/jq.nix
    ../modules/packages/starship.nix
    ../modules/packages/tmux.nix
    ../modules/packages/zoxide.nix
    ../modules/packages/zsh-fzf-tab.nix
    ../modules/shell.nix
    ../modules/sops-systemd-activation.nix
    ../modules/sudo.nix
    ../modules/user-account.nix
  ];
}
