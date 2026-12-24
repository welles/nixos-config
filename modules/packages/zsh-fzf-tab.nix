# Replaces zsh's Tab completion menu with an fzf list.
#
# Home Manager sources plugins after oh-my-zsh (which resets the Tab binding)
# and before fzf's own integration, which then falls back to fzf-tab for
# everything but its "**" trigger. fzf-tab needs that order.
{pkgs, ...}: {
  home-manager.sharedModules = [
    {
      programs.zsh.plugins = [
        {
          name = "fzf-tab";
          src = pkgs.zsh-fzf-tab;
          file = "share/fzf-tab/fzf-tab.plugin.zsh";
        }
      ];
    }
  ];
}
