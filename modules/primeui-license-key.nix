# Read the host's SOPS secret at login so the license key stays out of the Nix store.
{
  config,
  user,
  ...
}: let
  key = config.sops.secrets."primeui-license-key".path;
in {
  sops.secrets."primeui-license-key" = {
    owner = user;
    mode = "0400";
  };

  environment.extraInit = ''
    if [ -r ${key} ]; then
      PRIMEUI_LICENSE_KEY="$(cat ${key})"
      export PRIMEUI_LICENSE_KEY
    fi
  '';
}
