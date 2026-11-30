{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
  cryptography,
  requests,
  urllib3,
}:
buildPythonPackage (finalAttrs: {
  pname = "keeper-secrets-manager-core";
  version = "18.0.0";
  pyproject = true;

  src = fetchPypi {
    pname = "keeper_secrets_manager_core";
    inherit (finalAttrs) version;
    hash = "sha256-v/i9iR+fPLZUUm70ukjXQRJ/c9eG9b2m3uYg0srslVA=";
  };

  build-system = [setuptools];

  # Workaround (CURRENT_WORKAROUNDS.md): 18.0.0 requires urllib3>=2.8.0, which
  # nixpkgs does not have yet. Drop once python3Packages.urllib3 is >= 2.8.0.
  pythonRelaxDeps = ["urllib3"];

  dependencies = [
    cryptography
    requests
    urllib3
  ];

  pythonImportsCheck = ["keeper_secrets_manager_core"];

  meta = {
    description = "Keeper Secrets Manager Python SDK";
    homepage = "https://github.com/Keeper-Security/secrets-manager";
    license = lib.licenses.mit;
  };
})
