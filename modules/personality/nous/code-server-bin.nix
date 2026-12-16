{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  libkrb5,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "code-server";
  version = "4.146.0";

  src = fetchurl {
    url = "https://github.com/coder/code-server/releases/download/v${finalAttrs.version}/code-server-${finalAttrs.version}-linux-amd64.tar.gz";
    hash = "sha256-z36Cyl/h32ZNQ6Q9kAw8lxD480A6Xo0OGPahLRDXQBs=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  # libstdc++ for node and the native addons.
  buildInputs = [
    stdenv.cc.cc.lib
    libkrb5
  ];

  # Stripping the bundled node is pointless and slow.
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    mkdir --parents $out/libexec $out/bin
    cp --recursive --no-target-directory . $out/libexec/code-server

    # Microsoft account sign-in; native libs need GTK/webkit, useless on a headless server.
    rm --recursive $out/libexec/code-server/lib/vscode/extensions/microsoft-authentication

    # Skip bin/code-server (sh script locating lib/node); exec the bundled node directly.
    makeWrapper $out/libexec/code-server/lib/node $out/bin/code-server \
      --add-flags $out/libexec/code-server

    runHook postInstall
  '';

  passthru = {
    # vscode-with-extensions compatibility
    executableName = "code-server";
    longName = "Visual Studio Code Server";
  };

  meta = {
    description = "Run VS Code on a remote server (upstream binary release)";
    homepage = "https://github.com/coder/code-server";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "code-server";
  };
})
