#!/bin/bash
# No host build tool or simulator can be reached through this PATH.
set -euo pipefail
script=$(cd "$(dirname "$0")/../.." && pwd)/tools/ios-app
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/apple project" "$work/bin"
cd "$work/apple project"
bin=$work/bin
ln -s "$(command -v awk)" "$bin/awk"
cat > "$bin/fixture" <<'SH'
#!/bin/bash
set -eu
tool=${0##*/}
printf '%s' "$tool" >> "$LOG"
printf ' <%s>' "$@" >> "$LOG"
echo >> "$LOG"
case "$tool" in
  plutil) echo org.example.trails ;;
  xcrun)
    if [ "$2" = list ]; then
      echo '-- watchOS 26.0 --'
      echo '    Watch (CCCCCCCC-1111-2222-3333-444444444444) (Booted)'
      echo '-- iOS 26.0 --'
      echo "    iPhone Pro (Test) ($FIRST) (Shutdown)"
      echo "    iPhone Mini ($SECOND) (Booted)"
    fi ;;
esac
SH
chmod +x "$bin/fixture"
for tool in git tuist xcodebuild xcrun plutil open; do ln -s fixture "$bin/$tool"; done
export LOG="$work/commands"
export FIRST=AAAAAAAA-1111-2222-3333-444444444444 SECOND=BBBBBBBB-1111-2222-3333-444444444444
invoke() {
  : > "$LOG"
  PATH="$bin" "$script" "$@" > "$work/output" 2>&1
}
build="xcodebuild <-workspace> <$PWD/Trails.xcworkspace> <-scheme> <Trails> <-configuration> <Debug> <-destination>"
derived="$PWD/.build/DerivedData"
invoke build Trails
grep -Fx 'Building with xcodebuild' "$work/output"
diff -u - "$LOG" <<END
tuist <generate> <--no-open>
$build <generic/platform=iOS Simulator> <-derivedDataPath> <$derived> <build>
END
cat "$LOG"
app="$derived/Build/Products/Debug-iphonesimulator/Trails.app"
invoke run Trails 'iPhone Pro (Test)'
diff -u - "$LOG" <<END
tuist <generate> <--no-open>
xcrun <simctl> <list> <devices> <available>
$build <platform=iOS Simulator,id=$FIRST> <-derivedDataPath> <$derived> <build>
plutil <-extract> <CFBundleIdentifier> <raw> <-o> <-> <$app/Info.plist>
xcrun <simctl> <bootstatus> <$FIRST> <-b>
open <-a> <Simulator>
xcrun <simctl> <install> <$FIRST> <$app>
xcrun <simctl> <launch> <--terminate-running-process> <$FIRST> <org.example.trails>
END
invoke run Trails
grep -Fx "xcrun <simctl> <bootstatus> <$SECOND> <-b>" "$LOG"
if invoke run Trails Unknown; then exit 1; fi
grep -F 'xcrun simctl list devices available' "$work/output"

ln -s fixture "$bin/super-build"
for action in build run; do
  invoke "$action" Trails 'iPhone Mini'
  grep -Fx 'Building with super-build' "$work/output"
  diff -u - "$LOG" <<END
tuist <generate> <--no-open>
git <rev-parse> <--show-toplevel>
super-build <xcode> <$action> <--workspace> <$PWD/Trails.xcworkspace> <--scheme> <Trails> <--platform> <ios-simulator> <--device> <iPhone Mini> <--format> <text>
END
done
rm "$bin/super-build" "$bin/xcodebuild"
if invoke build Trails; then exit 1; fi
grep -F 'mas install 497799835' "$work/output"
rm "$bin/tuist"
if invoke build Trails; then exit 1; fi
grep -F 'brew install tuist' "$work/output"
