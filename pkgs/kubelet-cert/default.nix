{
  lib,
  python3Packages,
  kubectl,
}:
python3Packages.buildPythonApplication {
  pname = "kubelet-cert";
  version = "0.1.0";
  pyproject = true;
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./pyproject.toml
      ./kubelet_cert
      ./tests
    ];
  };
  build-system = [ python3Packages.setuptools ];
  dependencies = [ python3Packages.cryptography ];
  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [ kubectl ])
  ];
  nativeCheckInputs = [ python3Packages.pytestCheckHook ];
  pythonImportsCheck = [
    "kubelet_cert.cli"
    "kubelet_cert.token"
  ];
  meta.mainProgram = "kubelet-cert";
}
