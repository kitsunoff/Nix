# DeepSeek Harness (dsh) - agent harness with a web UI
# https://github.com/deepseek-ai/deepseek-harness
# The npm package ships no lockfile for its 91 dependencies, so it runs
# through npx at a pinned version, like vibe-kanban. It needs the official
# Node.js build (see nodejs-official.nix).
{
  lib,
  stdenv,
  makeWrapper,
  nodejs,
}:

stdenv.mkDerivation rec {
  pname = "deepseek-harness";
  version = "0.2.2-rc.5";

  dontUnpack = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    makeWrapper ${nodejs}/bin/npx $out/bin/dsh \
      --prefix PATH : ${nodejs}/bin \
      --add-flags "--yes" \
      --add-flags "--package=@deepseek-ai/dsh@${version}" \
      --add-flags "--" \
      --add-flags "dsh"

    runHook postInstall
  '';

  meta = {
    description = "DeepSeek agent harness with a web UI";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    inherit (nodejs.meta) platforms;
  };
}
