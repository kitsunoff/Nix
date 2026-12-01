# Official Node.js binaries from nodejs.org
# DeepSeek Harness loads a native addon that locates Node internals by
# reading the node binary's machine code and only recognizes the official
# builds; the nixpkgs build fails with "x64 sysv getter is not a recognized
# this->field accessor".
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
}:

stdenv.mkDerivation rec {
  pname = "nodejs-official";
  version = "24.14.0";

  src = fetchurl {
    url = "https://nodejs.org/dist/v${version}/node-v${version}-linux-x64.tar.xz";
    hash = "sha256-Qc15u3h3yBYFqeaOxMkVR3dPRqQMZ6F+NNcXnvEXKd8=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r bin include lib share $out/
    runHook postInstall
  '';

  meta = {
    description = "Official Node.js binaries";
    homepage = "https://nodejs.org";
    license = lib.licenses.mit;
    mainProgram = "node";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
