# Print Vault: a local Electron app that keeps the 3D prints that came out right
# (their STL/STEP/3MF files, what was changed to make them good, and a print log).
# Plain Electron from nixpkgs plus a dependency-free app directory; nothing to fetch.
{
  lib,
  stdenvNoCC,
  electron,
  makeWrapper,
  copyDesktopItems,
  makeDesktopItem,
  librsvg,
  nodejs,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "print-vault";
  version = "0.1.0";

  src = ./app;

  nativeBuildInputs = [
    makeWrapper
    copyDesktopItems
    librsvg
    nodejs
  ];

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    node --test "test/*.test.js"
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/print-vault $out/bin $out/share/icons/hicolor/scalable/apps
    cp -r main.js preload.js package.json lib renderer $out/share/print-vault/
    rsvg-convert -w 256 -h 256 icon.svg -o $out/share/print-vault/icon.png
    install -Dm444 icon.svg $out/share/icons/hicolor/scalable/apps/print-vault.svg
    install -Dm444 $out/share/print-vault/icon.png $out/share/icons/hicolor/256x256/apps/print-vault.png

    makeWrapper ${lib.getExe electron} $out/bin/print-vault \
      --add-flags $out/share/print-vault \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations}}"
    runHook postInstall
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "print-vault";
      exec = "print-vault %F";
      icon = "print-vault";
      desktopName = "Print Vault";
      comment = finalAttrs.meta.description;
      categories = [
        "Graphics"
        "3DGraphics"
        "Utility"
      ];
      keywords = [
        "3d"
        "printing"
        "stl"
        "3mf"
        "prusaslicer"
      ];
    })
  ];

  meta = {
    description = "Keep the 3D prints that came out right: files, what was changed, and when they were printed";
    license = lib.licenses.mit;
    mainProgram = "print-vault";
    platforms = electron.meta.platforms;
  };
})
