#!/bin/zsh
# Fast local build of RustDesk Phone (arm64) on this Mac, then install over USB.
#
# Only the Flutter app (UI, gestures, strips, Earshot bar) is built here. The Rust engine
# (librustdesk.so) and the generated bridge come from a GitHub "Phone APK (arm64)" run,
# because they only change when Rust code changes:
#   ./build-phone.sh                 build + install
#   ./build-phone.sh --no-install    build only
#   ./build-phone.sh --engine <run>  refresh engine + bridge from that GitHub run first
#
# Output: RustDesk-Phone-1.5.5.apk in this folder, signed with the key in
# ~/Projects/.rustdesk-phone-signing (same key as earlier installs, so it updates in place).
set -e
cd "${0:A:h}"
ROOT=$PWD
FLUTTER_HOME=$HOME/Projects/.tools/flutter-3.24.5
SIGN=$HOME/Projects/.rustdesk-phone-signing
ENGINE=$HOME/Projects/.tools/rustdesk-engine   # librustdesk.so, libc++_shared.so, bridge/
export PATH=$FLUTTER_HOME/bin:/opt/homebrew/opt/openjdk@17/bin:$PATH
export JAVA_HOME=/opt/homebrew/opt/openjdk@17
export ANDROID_HOME=$HOME/Library/Android/sdk
# Gradle in this repo is capped at 1 GB, too little for a release build here.
export GRADLE_OPTS="-Xmx4g"
export ORG_GRADLE_PROJECT_org_gradle_jvmargs="-Xmx4g"
export RUSTLS_PV_MAVEN_DIR=$HOME/Projects/.tools/rustls-platform-verifier-android-0.1.1/maven

INSTALL=1
while [[ $# -gt 0 ]]; do
  case $1 in
    --no-install) INSTALL=0 ;;
    --engine) RUN=$2; shift ;;
  esac
  shift
done

fetch() {  # fetch <run> <artifact> <dir>: GitHub artifact downloads here drop often, so retry.
  local id=$(gh api repos/Naman503/rustdesk/actions/runs/$1/artifacts -q ".artifacts[]|select(.name==\"$2\")|.id")
  local tmp=$(mktemp -d)
  for i in 1 2 3 4 5 6; do
    gh api repos/Naman503/rustdesk/actions/artifacts/$id/zip > $tmp/a.zip 2>/dev/null && unzip -tq $tmp/a.zip >/dev/null 2>&1 && break
    echo "  retrying download ($i)…"; sleep 4
  done
  mkdir -p $3; unzip -o -q $tmp/a.zip -d $3; rm -rf $tmp
}

if [[ -n $RUN ]]; then
  echo "== Refreshing engine + bridge from GitHub run $RUN"
  rm -rf $ENGINE; mkdir -p $ENGINE/bridge
  fetch $RUN bridge-artifact $ENGINE/bridge
  fetch $RUN librustdesk.so.aarch64-linux-android $ENGINE
  mv $ENGINE/liblibrustdesk.so $ENGINE/librustdesk.so
  # libc++_shared.so must match the NDK the engine was built with: take it from that run's APK.
  fetch $RUN rustdesk-phone-apk $ENGINE/apk
  unzip -o -q -j $ENGINE/apk/*.apk 'lib/arm64-v8a/libc++_shared.so' -d $ENGINE; rm -rf $ENGINE/apk
fi
[[ -f $ENGINE/librustdesk.so && -f $ENGINE/libc++_shared.so ]] || { echo "No engine yet: run with --engine <GitHub run id>"; exit 1; }

echo "== Placing engine + bridge"
cp -R $ENGINE/bridge/. $ROOT/
JNI=$ROOT/flutter/android/app/src/main/jniLibs/arm64-v8a
mkdir -p $JNI; cp $ENGINE/librustdesk.so $ENGINE/libc++_shared.so $JNI/

echo "== Building (flutter build apk)"
KP=$ROOT/flutter/android/key.properties   # git-ignored; removed again below
PASS=$(cat $SIGN/pass.txt)
cat > $KP <<EOF
storeFile=$SIGN/release.jks
storePassword=$PASS
keyAlias=phone
keyPassword=$PASS
EOF
trap 'rm -f $KP' EXIT
cd $ROOT/flutter
flutter pub get --enforce-lockfile >/dev/null
flutter build apk --release --target-platform android-arm64 --split-per-abi
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk $ROOT/RustDesk-Phone-1.5.5.apk
cd $ROOT
echo "== Built: $ROOT/RustDesk-Phone-1.5.5.apk"

if [[ $INSTALL = 1 ]]; then
  adb install -r RustDesk-Phone-1.5.5.apk && echo "== Installed on the phone"
fi
