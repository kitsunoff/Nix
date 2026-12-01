# DeepSeek Harness (dsh) - agent harness with a web UI
# https://github.com/deepseek-ai/deepseek-harness
# The npm package ships no lockfile for its 91 dependencies, so it runs
# through npx at a pinned version, like vibe-kanban.
{
  lib,
  stdenv,
  makeWrapper,
  nodejs_24,
}:

stdenv.mkDerivation rec {
  pname = "deepseek-harness";
  version = "0.2.2-rc.5";

  dontUnpack = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    makeWrapper ${nodejs_24}/bin/npx $out/bin/dsh \
      --prefix PATH : ${nodejs_24}/bin \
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
    platforms = lib.platforms.all;
  };
}
