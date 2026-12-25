{
  lib,
  mcomix,
  python3,
  llvmPackages_21,
}:

let
  inherit (llvmPackages_21) libclang;

  pythonWithClang21 = python3.override {
    self = pythonWithClang21;
    packageOverrides = _: prev: {
      clang = (prev.clang.override { llvmPackages = llvmPackages_21; }).overridePythonAttrs {
        postPatch = ''
          cat > pyproject.toml <<EOF
          [build-system]
          requires = ["hatchling"]
          build-backend = "hatchling.build"
          [project]
          name = "clang"
          version = "${libclang.version}"
          EOF
          echo 'Config.set_library_path("${lib.getLib libclang}/lib")' >> clang/cindex.py
        '';
      };
    };
  };
in
mcomix.override { python3 = pythonWithClang21; }
