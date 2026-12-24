# FHS environment for AMD/Xilinx Vivado, Vitis and friends. The tools themselves are
# not packaged (huge, login-gated download); install them by hand into $XILINX_ROOT
# (default ~/Xilinx) from inside `xilinx-shell`, and the wrappers here find them.
# - Install: download the AMD Unified Installer .bin, then
#     xilinx-shell
#     sh ./FPGAs_AdaptiveSoCs_Unified_*_Lin64.bin   # install dir: ~/Xilinx
# - Both layouts work: ~/Xilinx/2025.2/Vivado (2025.1+) and ~/Xilinx/Vivado/2024.2.
#   The newest version is used unless XILINX_VERSION is set.
# - Skip the installer's cable driver step (it writes to /etc); the udev rules below
#   replace it.
{
  lib,
  buildFHSEnv,
  makeDesktopItem,
  ncurses,
  patchelf,
  runCommand,
  symlinkJoin,
  writeShellScript,
  writeShellScriptBin,
  writeTextFile,
}:
let
  launcher = writeShellScript "xilinx-launch" ''
    root="''${XILINX_ROOT:-$HOME/Xilinx}"
    ver="''${XILINX_VERSION:-}"
    if [ -z "$ver" ]; then
      ver=$(
        for d in "$root"/20[0-9][0-9].* "$root"/Vivado/20[0-9][0-9].* "$root"/Vitis/20[0-9][0-9].*; do
          [ -d "$d" ] && basename "$d"
        done | sort -V | tail -n 1
      )
    fi
    if [ -n "$ver" ]; then
      for product in Vivado Vitis Vitis_HLS; do
        for s in "$root/$ver/$product/settings64.sh" "$root/$product/$ver/settings64.sh"; do
          # shellcheck disable=SC1090
          [ -f "$s" ] && source "$s" >/dev/null
        done
        # settings64.sh is written late in the install; without it, still find the tools
        for b in "$root/$ver/$product/bin" "$root/$product/$ver/bin"; do
          [ -d "$b" ] && PATH="$b:$PATH"
        done
      done
    fi
    # Tells the wrappers below they are already inside the FHS env
    export XILINX_FHS=1

    # Java GUIs draw blank windows under non-reparenting WMs (Hyprland/XWayland)
    export _JAVA_AWT_WM_NONREPARENTING=1

    tool="$1"
    shift
    if [ "$tool" = shell ]; then
      exec bash "$@"
    fi
    if ! command -v "$tool" >/dev/null; then
      echo "$tool: not found under $root (version: ''${ver:-none})." >&2
      echo "Install it from inside xilinx-shell, or set XILINX_ROOT / XILINX_VERSION." >&2
      exit 127
    fi
    exec "$tool" "$@"
  '';

  # ncurses 6 with a split termlib breaks nixpkgs' postFixup, so for libtinfo.so.6 give
  # a copy of libncursesw (which holds all of tinfo) its own SONAME instead
  tinfo6 = runCommand "libtinfo6-compat" { nativeBuildInputs = [ patchelf ]; } ''
    install -Dm755 ${ncurses.out}/lib/libncursesw.so.6 $out/lib/libtinfo.so.6
    patchelf --set-soname libtinfo.so.6 $out/lib/libtinfo.so.6
  '';

  fhs = buildFHSEnv {
    name = "xilinx-fhs";
    targetPkgs =
      pkgs: with pkgs; [
        # Vivado / installer
        bash
        coreutils
        file
        fontconfig
        freetype
        glib
        glibcLocales
        gtk2
        gtk3
        libuuid
        libxcrypt
        libxcrypt-legacy
        lsb-release
        # Vivado links libncurses.so.5, libtinfo.so.5 and libtinfo.so.6. nixpkgs' ncurses
        # only symlinks those names to libncursesw, and ld.so.cache is keyed by SONAME,
        # so the loader never finds them. These must come before ncurses/ncurses5,
        # since the first package wins a file collision in the FHS rootfs.
        tinfo6
        ((ncurses5.override { unicodeSupport = false; }).overrideAttrs (old: {
          configureFlags = old.configureFlags ++ [ "--with-termlib" ];
        }))
        ncurses
        ncurses5
        nettools
        procps
        stdenv.cc.cc.lib
        unzip
        which
        zlib
        libx11
        libxext
        libxft
        libxi
        libxrandr
        libxrender
        libxtst
        # Linked by Vivado's own libs (bundled cairo, memjack, dtc, lopper)
        dtc
        elfutils
        gmp
        libpng
        libunwind
        libyaml
        pixman
        sqlite
        # xsct refuses to start without it
        xlsclients
        # JavaFX / CEF parts of the GUI
        cairo
        gdk-pixbuf
        krb5
        libGL
        libxscrnsaver
        libxxf86vm
        nspr
        pango
        # Vitis: make/gcc for host builds, graphviz, and the Electron-based IDE
        alsa-lib
        at-spi2-atk
        cups
        dbus
        expat
        gcc
        gnumake
        graphviz
        libdrm
        libgbm
        libsecret
        libxkbcommon
        nss
        python3
        libxcb
        libxcomposite
        libxdamage
        libxfixes
        libxshmfence
        # JTAG (hw_server ships its own libusb, but some tools dlopen the system one)
        libusb1
        udev
      ];
    runScript = launcher;
  };

  # Inside the FHS env this wrapper is only reached when the real tool is missing;
  # re-entering would nest bwrap until it fails with ENOSPC.
  tool =
    name:
    writeShellScriptBin name ''
      if [ -n "''${XILINX_FHS:-}" ]; then
        echo "${name}: not found in the Xilinx install (only this wrapper is on PATH)." >&2
        exit 127
      fi
      exec ${fhs}/bin/xilinx-fhs ${name} "$@"
    '';

  # Replaces the installer's install_drivers step (52-xilinx-*.rules), with uaccess
  # instead of world-writable devices. The generic FTDI JTAG IDs cover boards whose
  # USB-JTAG EEPROM isn't branded Digilent/Xilinx (openFPGALoader still drives those).
  udevRules = writeTextFile {
    name = "xilinx-udev-rules";
    destination = "/lib/udev/rules.d/70-xilinx-jtag.rules";
    text = ''
      # Digilent cables and boards
      SUBSYSTEM=="usb", ATTR{idVendor}=="1443", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="0403", ATTR{manufacturer}=="Digilent", TAG+="uaccess"
      # Xilinx-branded FTDI cables and boards
      SUBSYSTEM=="usb", ATTR{idVendor}=="0403", ATTR{manufacturer}=="Xilinx", TAG+="uaccess"
      # Generic FT2232H / FT232H / FT4232H JTAG
      SUBSYSTEM=="usb", ATTR{idVendor}=="0403", ATTR{idProduct}=="6010", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="0403", ATTR{idProduct}=="6011", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="0403", ATTR{idProduct}=="6014", TAG+="uaccess"
      # Platform Cable USB / USB II (already-loaded firmware)
      SUBSYSTEM=="usb", ATTR{idVendor}=="03fd", TAG+="uaccess"
    '';
  };

  desktopItem = makeDesktopItem {
    name = "vivado";
    desktopName = "Vivado";
    genericName = "FPGA design suite";
    exec = "vivado";
    categories = [
      "Development"
      "Electronics"
    ];
    startupWMClass = "Vivado";
  };
in
symlinkJoin {
  name = "xilinx";
  paths = [
    (writeShellScriptBin "xilinx-shell" ''exec ${fhs}/bin/xilinx-fhs shell "$@"'')
    (tool "vivado")
    (tool "vitis")
    (tool "vitis_hls")
    (tool "xsct")
    (tool "xsdb")
    (tool "hw_server")
    (tool "bootgen")
    (tool "updatemem")
    udevRules
    desktopItem
  ];

  meta = {
    description = "FHS wrappers for a user-installed AMD/Xilinx Vivado and Vitis";
    platforms = [ "x86_64-linux" ];
    mainProgram = "vivado";
    license = lib.licenses.mit;
  };
}
