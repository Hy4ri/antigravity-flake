{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  icoutils,
  makeShellWrapper,
  callPackage,
  undmg,
  # Electron dynamic linking dependencies for Linux
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  atk,
  cairo,
  dbus,
  expat,
  fontconfig,
  freetype,
  gdk-pixbuf,
  glib,
  gtk3,
  wrapGAppsHook3,
  libdrm,
  libGL,
  libgbm,
  libX11,
  libXcomposite,
  libXcursor,
  libXdamage,
  libXext,
  libXfixes,
  libXi,
  libxkbcommon,
  libXrandr,
  libXrender,
  libXt,
  libXtst,
  libxcb,
  libuuid,
  libxml2,
  nspr,
  nss,
  pango,
  systemd,
  wayland,
  vulkan-loader,
  libpulseaudio,
  libsecret,
  libnotify,
  xdg-utils,
}:

let
  hubData = (builtins.fromJSON (builtins.readFile ./version.json)).hub;
  version = hubData.version;
  system = stdenv.hostPlatform.system;
  isDarwin = stdenv.hostPlatform.isDarwin;
  nixSandboxSetup = callPackage ./nix-sandbox-setup.nix {};

  platformAttrs = {
    x86_64-linux = {
      arch = "linux-x64";
      filename = "Antigravity.tar.gz";
      extractDir = "Antigravity-x64";
      hash = hubData.hashes.x86_64-linux;
    };
    aarch64-linux = {
      arch = "linux-arm";
      filename = "Antigravity.tar.gz";
      extractDir = "Antigravity-arm64";
      hash = hubData.hashes.aarch64-linux;
    };
    x86_64-darwin = {
      arch = "darwin-x64";
      filename = "Antigravity.dmg";
      extractDir = "";
      hash = hubData.hashes.x86_64-darwin;
    };
    aarch64-darwin = {
      arch = "darwin-arm";
      filename = "Antigravity.dmg";
      extractDir = "";
      hash = hubData.hashes.aarch64-darwin;
    };
  };

  attrs = platformAttrs.${system} or (throw "Unsupported system: ${system}");
  url = "https://storage.googleapis.com/antigravity-public/antigravity-hub/${version}/${attrs.arch}/${attrs.filename}";

  runtimeLibs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    dbus
    expat
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    libdrm
    libGL
    libgbm
    libX11
    libXcomposite
    libXcursor
    libXdamage
    libXext
    libXfixes
    libXi
    libxkbcommon
    libXrandr
    libXrender
    libXt
    libXtst
    libxcb
    libuuid
    libxml2
    nspr
    nss
    pango
    systemd
    wayland
    vulkan-loader
    libpulseaudio
    libsecret
    libnotify
    stdenv.cc.cc
  ];
in

stdenv.mkDerivation {
  pname = "antigravity";
  inherit version;

  src = fetchurl {
    inherit url;
    sha256 = attrs.hash;
  };

  nativeBuildInputs = if isDarwin then [
    undmg
  ] else [
    autoPatchelfHook
    icoutils
    makeShellWrapper
    wrapGAppsHook3
  ];

  dontWrapGApps = !isDarwin;

  runtimeDependencies = lib.optionals (!isDarwin) (
    map lib.getLib [
      libnotify
      libpulseaudio
      libsecret
      systemd
      wayland
      vulkan-loader
    ]
  );

  appendRunpaths = lib.optionals (!isDarwin) [
    "${lib.getLib libGL}/lib"
    "${lib.getLib vulkan-loader}/lib"
  ];

  buildInputs = lib.optionals (!isDarwin) runtimeLibs;

  sourceRoot = if isDarwin then "." else null;

  unpackPhase = lib.optionalString (!isDarwin) ''
    runHook preUnpack
    tar -xzf $src
    runHook postUnpack
  '';

  installPhase = if isDarwin then ''
    runHook preInstall
    mkdir -p $out/Applications
    cp -r "Antigravity.app" $out/Applications/
    runHook postInstall
  '' else ''
    runHook preInstall

    mkdir -p "$out/opt/antigravity"
    cp -r "${attrs.extractDir}"/* "$out/opt/antigravity/"

    # Desktop Icon
    icon_src="$out/opt/antigravity/resources/app.asar.unpacked/icon.ico"
    if [ -f "$icon_src" ]; then
      mkdir -p "$out/share/icons/hicolor/256x256/apps"
      icotool -x -w 256 -h 256 -o "$out/share/icons/hicolor/256x256/apps/antigravity.png" "$icon_src"
    fi

    # Desktop Launcher
    mkdir -p $out/share/applications
    cat > "$out/share/applications/antigravity-app.desktop" << EOF
[Desktop Entry]
Name=Antigravity
Exec=$out/bin/antigravity-app %u
Icon=antigravity
Type=Application
StartupWMClass=Antigravity
Categories=Development;
Comment=Google Antigravity Desktop Hub
MimeType=x-scheme-handler/antigravity;
EOF

    runHook postInstall
  '';

  postFixup = lib.optionalString (!isDarwin) ''
    mkdir -p $out/bin
    makeShellWrapper "$out/opt/antigravity/antigravity-app" "$out/bin/antigravity-app" \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : ${lib.makeBinPath [ xdg-utils ]} \
      --add-flags "--password-store=basic" \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations}}" \
      --run "${nixSandboxSetup}/bin/antigravity-nix-sandbox-setup hub"
  '';

  meta = {
    description = "Google Antigravity Hub";
    homepage = "https://antigravity.google";
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    mainProgram = "antigravity-app";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
  };
}
