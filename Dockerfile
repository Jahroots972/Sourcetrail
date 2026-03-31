###############################################################################
# Dockerfile — Build Sourcetrail AppImage in an isolated Arch container
#
# Usage:
#   docker build --output type=local,dest=./out .
#   # or:
#   ./build.sh
###############################################################################
FROM archlinux:base-devel AS builder

# ── System packages ──────────────────────────────────────────────────────────
RUN pacman -Syu --noconfirm && pacman -S --noconfirm --needed \
    # Build tools
    cmake ninja git curl file patchelf imagemagick \
    # Clang / LLVM (pinned to 20 — Sourcetrail is incompatible with clang 22+)
    clang20 lld20 llvm20 \
    # Qt 6
    qt6-base qt6-svg qt6-5compat qt6-wayland \
    # Boost
    boost boost-libs \
    # Other deps
    sqlite tinyxml icu \
    # Java (for Java indexer)
    jdk21-openjdk maven \
    # AppImage tooling deps
    fuse2 desktop-file-utils \
    && pacman -Scc --noconfirm

# ── AppImage tools ───────────────────────────────────────────────────────────
RUN curl -fSL -o /usr/local/bin/linuxdeploy \
        "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage" && \
    chmod +x /usr/local/bin/linuxdeploy && \
    curl -fSL -o /usr/local/bin/linuxdeploy-plugin-qt \
        "https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-x86_64.AppImage" && \
    chmod +x /usr/local/bin/linuxdeploy-plugin-qt

# linuxdeploy AppImages need --appimage-extract-and-run inside Docker (no FUSE)
ENV APPIMAGE_EXTRACT_AND_RUN=1

# ── Copy source from repo ────────────────────────────────────────────────────
WORKDIR /build
COPY . src/

# Init submodules if needed
RUN cd src && git submodule update --init --recursive 2>/dev/null || true

# ── Prepare source ───────────────────────────────────────────────────────────
RUN magick src/src/resources/icon/logo_1024_1024.png \
        -resize 512x512 src/src/resources/icon/logo_512_512.png && \
    # Relax version checks
    sed -i 's/FATAL_ERROR/WARNING/g' src/cmake/Sourcetrail.cmake && \
    sed -i 's/set(BOOST_MAX_VERSION [0-9.]*)/set(BOOST_MAX_VERSION 99.99)/' src/CMakeLists.txt

# ── Build ────────────────────────────────────────────────────────────────────
ENV CC=/usr/lib/llvm20/bin/clang
ENV CXX=/usr/lib/llvm20/bin/clang++
ENV LDFLAGS="-fuse-ld=lld"
ENV PATH="/usr/lib/llvm20/bin:${PATH}"
ENV LD_LIBRARY_PATH="/usr/lib/llvm20/lib"
ENV JAVA_HOME=/usr/lib/jvm/java-21-openjdk

RUN cmake -B build -S src -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DBUILD_CXX_LANGUAGE_PACKAGE=ON \
        -DBUILD_JAVA_LANGUAGE_PACKAGE=ON \
        -DBUILD_PYTHON_LANGUAGE_PACKAGE=OFF \
        -DBUILD_UNIT_TESTS_PACKAGE=OFF \
        -DClang_DIR=/usr/lib/llvm20/lib/cmake/clang \
        -DLLVM_DIR=/usr/lib/llvm20/lib/cmake/llvm \
        -Wno-dev && \
    cmake --build build -j"$(nproc)"

# ── Assemble AppDir ──────────────────────────────────────────────────────────
RUN mkdir -p AppDir/usr/bin \
             AppDir/usr/lib/sourcetrail \
             AppDir/usr/share/applications \
             AppDir/usr/share/icons/hicolor/512x512/apps && \
    # Binaries
    cp build/app/Sourcetrail    AppDir/usr/lib/sourcetrail/sourcetrail && \
    cp build/app/sourcetrail_indexer AppDir/usr/lib/sourcetrail/sourcetrail_indexer && \
    patchelf --set-rpath '$ORIGIN:$ORIGIN/../lib' AppDir/usr/lib/sourcetrail/sourcetrail && \
    patchelf --set-rpath '$ORIGIN:$ORIGIN/../lib' AppDir/usr/lib/sourcetrail/sourcetrail_indexer && \
    # Data
    cp -r src/bin/app/data AppDir/usr/lib/sourcetrail/data && \
    cp -r src/bin/app/user AppDir/usr/lib/sourcetrail/user && \
    (cp -r build/app/data/cxx AppDir/usr/lib/sourcetrail/data/cxx 2>/dev/null || true) && \
    (cp -rn build/app/data/java/. AppDir/usr/lib/sourcetrail/data/java/ 2>/dev/null || true) && \
    # Launcher symlink
    ln -sf ../lib/sourcetrail/sourcetrail AppDir/usr/bin/sourcetrail && \
    # Icon
    cp src/src/resources/icon/logo_512_512.png \
       AppDir/usr/share/icons/hicolor/512x512/apps/sourcetrail.png

# Desktop file
RUN printf '[Desktop Entry]\n\
Name=Sourcetrail\n\
Comment=Interactive source code explorer\n\
Exec=sourcetrail %%U\n\
Icon=sourcetrail\n\
Terminal=false\n\
Type=Application\n\
Categories=Development;IDE;\n\
StartupWMClass=sourcetrail\n' > AppDir/usr/share/applications/sourcetrail.desktop

# AppRun
RUN printf '#!/usr/bin/env bash\n\
SELF="$(readlink -f "$0")"\n\
APPDIR="$(dirname "$SELF")"\n\
export PATH="$APPDIR/usr/bin:$APPDIR/usr/lib/sourcetrail:$PATH"\n\
export LD_LIBRARY_PATH="$APPDIR/usr/lib:$APPDIR/usr/lib/sourcetrail:${LD_LIBRARY_PATH:-}"\n\
export QT_PLUGIN_PATH="$APPDIR/usr/plugins:${QT_PLUGIN_PATH:-}"\n\
export QT_QPA_PLATFORM_PLUGIN_PATH="$APPDIR/usr/plugins/platforms"\n\
export QT_XKB_CONFIG_ROOT="/usr/share/X11/xkb:${QT_XKB_CONFIG_ROOT:-}"\n\
export QT_QPA_FONTDIR="$APPDIR/usr/lib/sourcetrail/data/fonts:${QT_QPA_FONTDIR:-}"\n\
export SOURCETRAIL_VIA_SCRIPT=1\n\
export OPENSSL_CONF=/etc/ssl/\n\
export XDG_DATA_DIRS="$APPDIR/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"\n\
exec "$APPDIR/usr/lib/sourcetrail/sourcetrail" "$@"\n' > AppDir/AppRun && \
    chmod +x AppDir/AppRun

# ── Bundle libraries & create AppImage ───────────────────────────────────────
ENV QMAKE=/usr/lib/qt6/bin/qmake
ENV EXTRA_QT_PLUGINS="svg;iconengines;wayland-decoration-client;wayland-graphics-integration-client;wayland-shell-integration"
# Disable stripping — linuxdeploy's bundled strip is too old for Arch's .relr.dyn ELF sections
ENV NO_STRIP=1

RUN linuxdeploy \
        --appdir AppDir \
        --executable AppDir/usr/lib/sourcetrail/sourcetrail \
        --executable AppDir/usr/lib/sourcetrail/sourcetrail_indexer \
        --desktop-file AppDir/usr/share/applications/sourcetrail.desktop \
        --icon-file AppDir/usr/share/icons/hicolor/512x512/apps/sourcetrail.png \
        --plugin qt

# Copy wayland platform plugin + deps AFTER linuxdeploy (it wipes the dir)
RUN cp -v /usr/lib/qt6/plugins/platforms/libqwayland*.so AppDir/usr/plugins/platforms/ && \
    # Copy wayland-related plugin dirs
    cp -rv /usr/lib/qt6/plugins/wayland-*/ AppDir/usr/plugins/ 2>/dev/null || true && \
    # Bundle wayland client libs needed by the plugin
    for lib in libwayland-client.so libwayland-cursor.so libwayland-egl.so; do \
        src=$(find /usr/lib -maxdepth 1 -name "${lib}*" | head -1); \
        [ -n "$src" ] && cp -vn "$src" AppDir/usr/lib/ || true; \
    done

# Now generate the AppImage
RUN OUTPUT=/Sourcetrail.AppImage linuxdeploy --appdir AppDir --output appimage && \
    mv Sourcetrail*.AppImage /Sourcetrail.AppImage 2>/dev/null || true

# ── Output stage: just the AppImage ──────────────────────────────────────────
FROM scratch AS export
COPY --from=builder /Sourcetrail.AppImage /Sourcetrail-x86_64.AppImage
