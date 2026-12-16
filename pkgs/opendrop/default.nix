# opendrop: open AirDrop implementation (https://github.com/seemoo-lab/opendrop).
# On Linux it needs OWL (https://github.com/seemoo-lab/owl) running to provide awdl0.
#
# src/ is upstream 11fe7ba (2026-08-17) with local hardening of the receive path:
# - uploads need an accepted /Ask: a zenity Accept/Decline dialog (60s timeout), a
#   terminal y/N prompt without a graphical session, or -y/--auto-accept
# - files land in a fresh dir under ~/.opendrop/received (-o to change); entries that
#   escape it, links and special files are refused (upstream extracted into the CWD
#   with libarchive's path checks disabled)
# - limits on body/chunk/upload size (--max-size), entry count, per-connection timeout
# - server bound to the AirDrop interface only, TLS >= 1.2, owner-only key dir
# - peer-supplied names stripped of terminal escapes
# - Pillow 10+ and importlib.resources fixes; unused requests deps dropped
{
  lib,
  python3Packages,
  fetchPypi,
  openssl,
  zenity,
}:
let
  fleep = python3Packages.buildPythonPackage rec {
    pname = "fleep";
    version = "1.0.1";
    pyproject = true;
    build-system = [ python3Packages.setuptools ];
    src = fetchPypi {
      inherit pname version;
      hash = "sha256-yPYrJY7lNk1/bB7R8/J46ZAg/D8KYKJK0eEIRuMdEEw=";
    };
    pythonImportsCheck = [ "fleep" ];
  };
in
python3Packages.buildPythonApplication {
  pname = "opendrop";
  version = "0.13.0-unstable-2026-08-17";
  pyproject = true;

  src = ./src;

  build-system = [ python3Packages.setuptools ];

  dependencies = with python3Packages; [
    fleep
    ifaddr
    libarchive-c
    pillow
    zeroconf
  ];

  # openssl creates the TLS key on first run; zenity shows the accept dialog
  makeWrapperArgs = [
    "--prefix PATH : ${
      lib.makeBinPath [
        openssl
        zenity
      ]
    }"
  ];

  pythonImportsCheck = [ "opendrop" ];

  meta = {
    description = "Open Apple AirDrop implementation";
    homepage = "https://github.com/seemoo-lab/opendrop";
    license = lib.licenses.gpl3Plus;
    mainProgram = "opendrop";
    platforms = lib.platforms.linux;
  };
}
