# De quoi compiler et tester l'app ailleurs que sur son PC.
FROM ubuntu:24.04
ARG FLUTTER_REV
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip xz-utils zip clang cmake ninja-build pkg-config lld \
      libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev libwebkit2gtk-4.1-dev libstdc++-14-dev \
      libasound2-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
      xvfb xdotool imagemagick dbus-x11 libgl1-mesa-dri fonts-dejavu-core locales gnome-keyring \
 && locale-gen fr_FR.UTF-8 && rm -rf /var/lib/apt/lists/*
RUN useradd -m -u 1000 atelier 2>/dev/null || true
USER 1000
ENV HOME=/home/ubuntu
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
RUN git init -q $HOME/flutter && cd $HOME/flutter \
 && git remote add origin https://github.com/flutter/flutter.git \
 && git fetch -q --depth 1 origin $FLUTTER_REV && git checkout -q FETCH_HEAD
ENV PATH=/home/ubuntu/flutter/bin:/home/ubuntu/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN flutter config --no-analytics --no-cli-animations >/dev/null && flutter precache --linux
# sans l'historique, Flutter ne sait pas sa version : on lui met son étiquette
ARG FLUTTER_VERSION
RUN git -C $HOME/flutter tag $FLUTTER_VERSION && rm -f $HOME/flutter/bin/cache/flutter.version.json $HOME/flutter/version && flutter --version
# à part, pour ne pas refaire tout ce qui précède : ce que demandent Sentry, GTK et l’extension « jni »
USER root
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      libcurl4-openssl-dev libblkid-dev libunwind-dev libayatana-appindicator3-dev openjdk-21-jdk-headless && rm -rf /var/lib/apt/lists/*
USER 1000
WORKDIR /app
