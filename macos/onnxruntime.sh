#!/bin/sh
# Atlas: puts ONNX Runtime in the app, to read formulas on this Mac
# (lib/atlas/calc/inktex). Xcode runs it before it signs the app.
set -e
version=1.23.2
sum=49ae8e3a66ccb18d98ad3fe7f5906b6d7887df8a5edd40f49eb2b14e20885809
library=libonnxruntime.$version.dylib
kept="$PROJECT_DIR/Flutter/ephemeral/onnxruntime"
if [ ! -f "$kept/$version" ]; then
  rm -rf "$kept"
  mkdir -p "$kept"
  curl -fsSL --retry 3 -o "$kept/onnxruntime.tgz" \
    "https://github.com/microsoft/onnxruntime/releases/download/v$version/onnxruntime-osx-universal2-$version.tgz"
  echo "$sum  $kept/onnxruntime.tgz" | shasum -a 256 -c -
  tar xzf "$kept/onnxruntime.tgz" -C "$kept" --strip-components 1
  # some archives begin with « ./ », which counts as a folder
  find "$kept" -type f -name "$library" -exec mv {} "$kept/$library" \;
  rm "$kept/onnxruntime.tgz"
  touch "$kept/$version"
fi
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$frameworks"
cp -f "$kept/$library" "$frameworks/$library"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$frameworks/$library"
