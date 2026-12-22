FROM debian:trixie@sha256:db311a288aef4e4e0a3c2c1de9a948150774c7a16ac449fc117c899faff8902c
ENV LANG=C.UTF-8 ANDROID_HOME=/work/sdk
COPY install-deps.sh /tmp/
RUN bash /tmp/install-deps.sh
WORKDIR /work
ENV HOME=/work/home
ENTRYPOINT ["bash", "/source/build-aux/android/build.sh"]
