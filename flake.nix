{
  description = "Camoufox packaged with a Firefox-style wrapper layout";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = pkgs.lib;

      version = "135.0.1-beta.24";

      runtimeLibs = with pkgs; [
        # Core runtime
        stdenv.cc.cc.lib
        glib
        gtk3
        pango
        cairo
        gdk-pixbuf
        atk
        at-spi2-atk
        at-spi2-core
        libxkbcommon
        dbus
        alsa-lib
        fontconfig
        freetype
        libglvnd
        libdrm
        nss
        nspr

        # Browser integration/runtime features
        libnotify
        cups
        pciutils
        vulkan-loader
        libva
        libgbm
        pipewire
        libpulseaudio
        libcanberra-gtk3

        # X11/desktop libs
        libx11
        libxcomposite
        libxdamage
        libxext
        libxfixes
        libxrandr
        libxrender
        libxtst
        libxcb
        libxcursor
        libxi
        libxinerama
      ];

      runtimeLibPath = lib.makeLibraryPath runtimeLibs;
      runtimeBinPath = lib.makeBinPath [ pkgs.xdg-utils ];
      xdgDataPath =
        "${pkgs.adwaita-icon-theme}/share:"
        + "${pkgs.gsettings-desktop-schemas}/share:"
        + "${pkgs.gtk3}/share";

      camoufox-unwrapped = pkgs.stdenvNoCC.mkDerivation rec {
        pname = "camoufox-unwrapped";
        inherit version;

        src = pkgs.fetchzip {
          url = "https://github.com/daijro/camoufox/releases/download/v${version}/camoufox-${version}-lin.x86_64.zip";
          sha256 = "sha256-k5t12L5q0RG8Zun0SAjGthYQXUcf+xVHvk9Mknr97QY=";
          stripRoot = false;
        };

        nativeBuildInputs = [
          pkgs.jq
          pkgs.patchelf
        ];

        dontBuild = true;
        dontStrip = true;
        dontPatchELF = true;

        installPhase = ''
          runHook preInstall

          mkdir -p "$out/lib/camoufox"
          cp -a ./. "$out/lib/camoufox/"

          # Camoufox ships strict anti-network policies that can leave Firefox
          # with no valid default search engine in desktop/manual usage.
          # Keep the rest of policies, but drop the "None" search override
          # and keep built-in search engine add-ons installed.
          if [ -f "$out/lib/camoufox/distribution/policies.json" ]; then
            tmp_policies="$(mktemp)"
            jq '
              if .policies then
                .policies |= (
                  del(.SearchEngines)
                  | if (.Extensions and .Extensions.Uninstall) then
                      .Extensions.Uninstall |= map(select(test("@search\\.mozilla\\.org$") | not))
                    else
                      .
                    end
                )
              else
                .
              end
            ' "$out/lib/camoufox/distribution/policies.json" > "$tmp_policies"
            mv "$tmp_policies" "$out/lib/camoufox/distribution/policies.json"
          fi

          # Empty string here triggers ASRouter parse warnings on startup.
          if [ -f "$out/lib/camoufox/camoufox.cfg" ]; then
            sed -i 's|"browser.newtabpage.activity-stream.asrouter.providers.snippets", ""|"browser.newtabpage.activity-stream.asrouter.providers.snippets", "{}"|' "$out/lib/camoufox/camoufox.cfg"
          fi

          chmod +x "$out/lib/camoufox/camoufox"
          chmod +x "$out/lib/camoufox/camoufox-bin"

          # Camoufox releases may omit glxtest; Firefox expects it for GPU probing.
          if [ ! -e "$out/lib/camoufox/glxtest" ]; then
            ln -s ${pkgs.firefox-unwrapped}/lib/firefox/glxtest "$out/lib/camoufox/glxtest"
          fi

          # Patch only ELF interpreters; keep bundled libs unmodified.
          patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} "$out/lib/camoufox/camoufox"
          patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} "$out/lib/camoufox/camoufox-bin"

          runHook postInstall
        '';

        meta = with lib; {
          description = "A stealthy, minimalistic, custom build of Firefox for web scraping";
          homepage = "https://github.com/daijro/camoufox";
          license = licenses.mit;
          platforms = platforms.linux;
          mainProgram = "camoufox";
        };
      };

      camoufox = pkgs.stdenvNoCC.mkDerivation rec {
        pname = "camoufox";
        inherit version;

        nativeBuildInputs = [ pkgs.makeWrapper ];

        dontUnpack = true;
        dontBuild = true;

        buildCommand = ''
          mkdir -p "$out/bin" "$out/lib"
          ln -s ${camoufox-unwrapped}/lib/camoufox "$out/lib/camoufox"

          makeWrapper ${camoufox-unwrapped}/lib/camoufox/camoufox "$out/bin/camoufox" \
            --prefix LD_LIBRARY_PATH : "${runtimeLibPath}:${camoufox-unwrapped}/lib/camoufox" \
            --suffix PATH : "${runtimeBinPath}" \
            --suffix XDG_DATA_DIRS : "${xdgDataPath}" \
            --set MOZ_APP_LAUNCHER camoufox \
            --set MOZ_LEGACY_PROFILES 1 \
            --set MOZ_ALLOW_DOWNGRADE 1 \
            --set-default MOZ_ENABLE_WAYLAND 1 \
            --set-default LIBGL_ALWAYS_SOFTWARE 1 \
            --set-default MOZ_WEBRENDER 0 \
            --set-default MOZ_ACCELERATED 0 \
            --set-default GDK_DISABLE_GL 1

          makeWrapper ${camoufox-unwrapped}/lib/camoufox/camoufox-bin "$out/bin/camoufox-bin" \
            --prefix LD_LIBRARY_PATH : "${runtimeLibPath}:${camoufox-unwrapped}/lib/camoufox" \
            --set-default LIBGL_ALWAYS_SOFTWARE 1 \
            --set-default MOZ_WEBRENDER 0 \
            --set-default MOZ_ACCELERATED 0 \
            --set-default GDK_DISABLE_GL 1
        '';

        passthru = {
          unwrapped = camoufox-unwrapped;
        };

        meta = camoufox-unwrapped.meta // {
          description = "Camoufox browser wrapped with Nix runtime environment";
          mainProgram = "camoufox";
        };
      };
    in
    {
      packages.${system} = {
        camoufox-unwrapped = camoufox-unwrapped;
        camoufox = camoufox;
        default = camoufox;
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [ camoufox ];
      };
    };
}
