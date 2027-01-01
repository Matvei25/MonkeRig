#!/usr/bin/env bash
# Сборка APK для Quest 2 одной командой.
set -euo pipefail

PROJ="$(cd "$(dirname "$0")" && pwd)"
GODOT="$HOME/Apps/godot/Godot_v4.7.2-stable_linux.x86_64"
export JAVA_HOME="$HOME/Apps/jdk-17.0.21+9"
export ANDROID_HOME="$HOME/Apps/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$PROJ/build/release.keystore"
export GODOT_ANDROID_KEYSTORE_RELEASE_USER="gorillavr"
export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="gorilla123"
# глобальный ~/.gradle/gradle.properties тянет JDK 25, gradle 8.11 на нём падает
export GRADLE_OPTS="-Dorg.gradle.java.home=$JAVA_HOME"

cd "$PROJ"
"$GODOT" --headless --path . --import > /dev/null 2>&1 || true
"$GODOT" --headless --path . --export-release "Quest"
if [ ! -f build/MonkeRig.apk ]; then
  echo "СБОРКА НЕ УДАЛАСЬ: build/MonkeRig.apk не появился" >&2
  exit 1
fi
ls -lh build/MonkeRig.apk
