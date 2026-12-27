{
  lib,
  buildNpmPackage,
  fetchNpmDeps,
  fetchurl,
  fetchzip,
  installShellFiles,
  jq,
}:

let
  pname = "opencli";
  version = "2.2.0";

  src = fetchzip {
    url = "https://registry.npmjs.org/@jackwener/opencli/-/opencli-${version}.tgz";
    hash = "sha256-S5Q4SPwSMOYr12ziYh7+hgKQuBxt7Nk8ILDEDe/+cvY=";
  };

  packageLock = fetchurl {
    url = "https://raw.githubusercontent.com/jackwener/OpenCLI/v${version}/package-lock.json";
    hash = "sha256-DeRvWzJItXxgXB4vnmp/6FD0OndaU8qcBv9oJDekc48=";
  };

  postPatch = ''
    cp --no-preserve=mode ${packageLock} package-lock.json
    jq 'del(.packages[] | select(.dev == true)) | del(.packages[""].devDependencies)' \
      package-lock.json > package-lock.json.tmp
    mv package-lock.json.tmp package-lock.json
    jq 'del(.devDependencies)' package.json > package.json.tmp
    mv package.json.tmp package.json

    substituteInPlace dist/src/update-check.js \
      --replace-fail 'npm install -g @jackwener/opencli' 'update-pins'
  '';
in
buildNpmPackage {
  inherit
    pname
    version
    src
    postPatch
    ;

  npmDeps = fetchNpmDeps {
    inherit src postPatch;
    name = "${pname}-${version}-npm-deps";
    hash = "sha256-T7cCjpydUDZCerVu9Ir+FYtasO1R/f4/S+ceaki8tY4=";
    nativeBuildInputs = [ jq ];
  };

  nativeBuildInputs = [
    installShellFiles
    jq
  ];

  dontNpmBuild = true;
  npmFlags = [
    "--omit=dev"
    "--ignore-scripts"
  ];

  postInstall = ''
    pkgRoot="$out/lib/node_modules/@jackwener/opencli"

    rm -rf "$pkgRoot/node_modules/@mixmark-io/domino/test"

    mkdir -p "$out/share/opencli"
    ln -s "$pkgRoot/skills" "$out/share/opencli/skills"

    installShellCompletion --cmd opencli \
      --bash <(cat <<'EOF'
    _opencli_completions() {
      local cur words cword
      _get_comp_words_by_ref -n : cur words cword
      local completions
      completions=$(opencli --get-completions --cursor "$cword" "''${words[@]:1}" 2>/dev/null)
      COMPREPLY=( $(compgen -W "$completions" -- "$cur") )
      __ltrim_colon_completions "$cur"
    }
    complete -F _opencli_completions opencli
    EOF
      ) \
      --fish <(cat <<'EOF'
    complete -c opencli -f -a '(
      set -l tokens (commandline -cop)
      set -l cursor (count (commandline -cop))
      opencli --get-completions --cursor $cursor $tokens[2..] 2>/dev/null
    )'
    EOF
      ) \
      --zsh <(cat <<'EOF'
    _opencli() {
      local -a completions
      local cword=$((CURRENT - 1))
      completions=(''${(f)"$(opencli --get-completions --cursor "$cword" "''${words[@]:1}" 2>/dev/null)"})
      compadd -a completions
    }
    _opencli
    EOF
      )
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    HOME="$TMPDIR" CI=1 "$out/bin/opencli" --version
    runHook postInstallCheck
  '';

  meta = {
    description = "General-purpose browser automation CLI and deterministic site adapters for AI agents";
    homepage = "https://github.com/jackwener/OpenCLI";
    downloadPage = "https://github.com/jackwener/OpenCLI/releases";
    license = lib.licenses.asl20;
    mainProgram = "opencli";
    platforms = lib.platforms.linux;
  };
}
