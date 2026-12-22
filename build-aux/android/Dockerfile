FROM debian:trixie@sha256:db311a288aef4e4e0a3c2c1de9a948150774c7a16ac449fc117c899faff8902c
ENV LANG=C.UTF-8 ANDROID_HOME=/work/sdk
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    libglib-perl libglib-object-introspection-perl libipc-run-perl libjson-perl \
    libset-scalar-perl libxml-libxml-perl libxml-libxslt-perl gir1.2-appstream-1.0 \
    gir1.2-gtk-4.0 gir1.2-adw-1 openjdk-21-jdk-headless build-essential glslc \
    gobject-introspection libglib2.0-dev libglib2.0-dev-bin libxml2-utils ninja-build \
    sassc gettext pkg-config cmake git curl unzip ca-certificates python3 python3-pip \
    python3-gi xz-utils valac blueprint-compiler libgtk-4-bin librsvg2-common adwaita-icon-theme \
    && python3 -m pip install --break-system-packages --no-cache-dir meson==1.12.0
# gnome.mkenums uses the absolute path from the host GLib pkg-config file.
RUN mv /usr/bin/glib-mkenums /usr/bin/glib-mkenums.host && \
    printf '%s\n' '#!/bin/sh' 'parser=/work/project/.pixiewood/bin-aarch64/subprojects/glib/gobject/glib-mkenums' \
    'if test -x "$parser"; then exec "$parser" "$@"; fi' 'exec /usr/bin/glib-mkenums.host "$@"' > /usr/bin/glib-mkenums && \
    chmod +x /usr/bin/glib-mkenums
WORKDIR /work
ENV HOME=/work/home
ENTRYPOINT ["bash", "/source/build-aux/android/build.sh"]
