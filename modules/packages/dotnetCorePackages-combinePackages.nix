{pkgs, ...}: let
  # The first SDK supplies the CLI. global.json selects the SDK per repository.
  dotnet = pkgs.dotnetCorePackages.combinePackages [
    pkgs.dotnet-sdk_11
    pkgs.dotnet-sdk_10
  ];
in {
  environment = {
    systemPackages = [dotnet];
    sessionVariables.DOTNET_ROOT = "${dotnet}/share/dotnet";
  };

  # Global tools installed with `dotnet tool install -g`.
  home-manager.sharedModules = [
    ({config, ...}: {
      home.sessionPath = ["${config.home.homeDirectory}/.dotnet/tools"];
    })
  ];
}
