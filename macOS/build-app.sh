#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
    echo "Fingerweg erfordert macOS und die Xcode Command Line Tools." >&2
    exit 1
fi

swift build -c release
bin_dir=$(swift build -c release --show-bin-path)

staging_dir=$(mktemp -d .build/fingerweg.XXXXXXXX)
trap 'rm -rf "$staging_dir"' EXIT
staged_app="$staging_dir/Fingerweg.app"
mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
cp macOS/Info.plist "$staged_app/Contents/Info.plist"
cp "$bin_dir/Fingerweg" "$staged_app/Contents/MacOS/Fingerweg"
codesign --force --sign - --identifier com.github.jb.fingerweg "$staged_app"

app=.build/Fingerweg.app
rm -rf "$app"
mv "$staged_app" "$app"
printf 'App erstellt: %s\n' "$app"
