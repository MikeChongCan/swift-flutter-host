# Map the Android ABI to Swift, NDK and Flutter names.
# An unpacked archive selects its own ABI. Source builds default to arm64.
android_configure_abi() {
  local manifest=$1/manifest.json packed=""
  if [ -f "$manifest" ]; then
    packed=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["target"])' "$manifest") || return
    case $packed in
      android-arm64) packed=arm64-v8a ;;
      android-x86_64) packed=x86_64 ;;
      android-armv7) packed=armeabi-v7a ;;
      *) echo "error: $packed is not an Android archive" >&2; return 1 ;;
    esac
  fi
  android_abi=${SWF_ANDROID_ABI:-${packed:-arm64-v8a}}
  if [ -n "$packed" ] && [ "$android_abi" != "$packed" ]; then
    echo "error: this archive is for $packed, requested $android_abi" >&2
    return 1
  fi
  case $android_abi in
    arm64-v8a)
      android_arch=aarch64 android_ndk_triple=aarch64-linux-android android_flutter=android-arm64
      android_clang_target=aarch64-linux-android28 android_machine=AArch64 ;;
    x86_64)
      android_arch=x86_64 android_ndk_triple=x86_64-linux-android android_flutter=android-x64
      android_clang_target=x86_64-linux-android28 android_machine='Advanced Micro Devices X86-64' ;;
    armeabi-v7a)
      android_arch=armv7 android_ndk_triple=arm-linux-androideabi android_flutter=android-arm
      android_clang_target=armv7a-linux-androideabi28 android_machine=ARM ;;
    *) echo "error: expected SWF_ANDROID_ABI=arm64-v8a, x86_64 or armeabi-v7a" >&2; return 1 ;;
  esac
}
