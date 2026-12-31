# For tools/android-swift and tools/prebuilt: builds a Swift package for one Android ABI. Source it, then call: android_build <package> [arguments]
# Leaves the folder of the results in $products. In an unpacked archive (docs/prebuilt.md) the package gets the ready modules of the archive.
# needs: SWIFT_SDKS (folder with the Android SDK bundle), ANDROID_NDK_HOME (the NDK from versions.env)
android_build() {
  android_build_config release "" "$@"
}

android_build_config() {
  local config=$1 scratch=$2; shift 2
  local tools version sdk clang package=$1 build use=(); shift
  tools=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  . "$tools/android-abi.sh"
  android_configure_abi "$tools/.." || return 1
  use=(-Xcc -DSWIFTUI_STATIC_RUNTIME -Xswiftc -DSWIFTUI_STATIC_RUNTIME)
  # Each Android app links the framework into one shared object. Let LLD
  # discard unreferenced Swift functions after localizing their symbols.
  # Splitting alone still marks each public function SHF_GNU_RETAIN.
  if [ "$config" = release ]; then
    use+=(-Xswiftc -Xfrontend -Xswiftc -function-sections -Xswiftc -Xfrontend -Xswiftc -internalize-at-link)
  fi
  # One NDK for the headers, the linker and the packed C++ library, and the same one that built Swift's own libraries: they use its C++ library.
  local pins=$tools/versions.env
  if [ ! -f "$pins" ]; then pins=$tools/../cli/versions.env; fi
  . "$pins" || return 1
  version=$NDK_VERSION
  build=${scratch:-$package/.build-android/ndk-$version}
  if [ -e "$tools/../manifest.json" ]; then
    local root commit host
    root=$(cd "$tools/.." && pwd)
    "$tools/check-swift" "$root/manifest.json" || return 1
    case $(uname -sm) in
      "Linux x86_64") host=linux-x64 ;;
      "Darwin arm64") host=macos-arm64 ;;
      *) host=$(uname -sm) ;;
    esac
    [ -x "$root/macros/$host/SwiftUIMacros" ] || { echo "error: this archive has no macro plug-in for $host, only for: $(ls "$root/macros")" >&2; return 1; }
    # A folder for each archive: SwiftPM does not see that files outside of the package are new.
    commit=$(sed -n 's/.*"commit": "\(.*\)".*/\1/p' "$root/manifest.json")
    build=$package/.build-android/prebuilt-$commit
    mkdir -p "$build"
    sed -e "s|@ROOT@|$root|g" -e "s|@HOST@|$host|g" "$root/lib/toolset.json" > "$build/toolset.json"
    use+=(--toolset "$build/toolset.json")
  fi
  grep -q "^Pkg.Revision = $version\$" "$ANDROID_NDK_HOME/source.properties" || { echo "error: $ANDROID_NDK_HOME is not NDK $version" >&2; return 1; }
  # SwiftPM looks at these too. If they name another NDK, it takes that one.
  export ANDROID_NDK_ROOT=$ANDROID_NDK_HOME ANDROID_NDK=$ANDROID_NDK_HOME
  sdk=$(ls -d "$SWIFT_SDKS"/*_android.artifactbundle/swift-android) || return 1
  if [ "$(cat "$sdk/ndk-sysroot/.version" 2>/dev/null)" != "$version" ]; then
    clang=$sdk/swift-resources/usr/lib/swift/clang
    if [ -L "$clang" ]; then rm "${clang:?}"; fi
    "$sdk/scripts/setup-android-sdk.sh" >&2 || return 1
    echo "$version" > "$sdk/ndk-sysroot/.version"
  fi
  # Source, debug and archive consumers all need the same interposition
  # flags and link-time check, including apps with their own linkerSettings.
  python3 "$tools/android-link.py" --foundation "$build/foundation" "$sdk" "$android_arch" || return 1
  SWIFTUI_CROSS_COMPILE=android swift build --package-path "$package" --scratch-path "$build" -c "$config" --static-swift-stdlib \
    --toolset "$build/foundation/links.json" \
    --swift-sdks-path "$SWIFT_SDKS" --swift-sdk "$android_arch-unknown-linux-android28" -Xbuild-tools-swiftc -DV57_ANDROID ${use[@]+"${use[@]}"} "$@" || return 1
  case "$config" in
    debug) products=$build/out/Products/Debug-android-$android_arch ;;
    release) products=$build/out/Products/Release-android-$android_arch ;;
  esac
}
