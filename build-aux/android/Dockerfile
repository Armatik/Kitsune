ARG RUNNER=altlinux.space/armatik/runner-android@sha256:affeafbc1c1f27609e4f08760a44cb44a5d9b82c549f2fb0be2817eab0716603
FROM ${RUNNER}
ENV LANG=C.UTF-8 ANDROID_HOME=/work/sdk
COPY prepare-glib.sh /tmp/
RUN bash /tmp/prepare-glib.sh
WORKDIR /work
ENV HOME=/work/home
ENTRYPOINT ["bash", "/source/build-aux/android/build.sh"]
