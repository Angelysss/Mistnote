# 在 lift 的项目根目录执行 . ./env/lift.sh，仅影响当前 shell。
if [ ! -x "$HOME/.local/share/dshgo-toolchain/flutter/bin/flutter" ] ||
   [ ! -x "$HOME/.local/share/dshgo-toolchain/jdk-17/bin/javac" ] ||
   [ ! -x "$HOME/.local/share/dshgo-toolchain/android-sdk/cmdline-tools/latest/bin/sdkmanager" ]; then
    printf '%s\n' '未找到 lift 的 Flutter、JDK 或 Android SDK，请核对 docs/ANDROID_BUILD.md。' >&2
    return 1
fi

export DSH_TOOLCHAIN="$HOME/.local/share/dshgo-toolchain"
export FLUTTER_ROOT="$DSH_TOOLCHAIN/flutter"
export ANDROID_HOME="$DSH_TOOLCHAIN/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export JAVA_HOME="$DSH_TOOLCHAIN/jdk-17"
export GRADLE_USER_HOME="$HOME/.gradle"
export FLUTTER_SUPPRESS_ANALYTICS=true
export DART_SUPPRESS_ANALYTICS=true

case "$PATH" in
    "$FLUTTER_ROOT/bin:$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:"*) ;;
    *) export PATH="$FLUTTER_ROOT/bin:$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH" ;;
esac

# Match the workstation caches. Public Pub and Flutter mirrors can be overridden.
export MIST_MIRRORS="${MIST_MIRRORS:-1}"
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"
