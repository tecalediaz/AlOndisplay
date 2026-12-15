#!/bin/sh
set -eu
cd "$(dirname "$0")"

APP="AlOndisplay.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

mkdir -p build
swiftc -O Tests/ParserTests.swift Sources/Assertions.swift Sources/DisplayArt.swift Sources/SessionText.swift Sources/LidHelper.swift Sources/TaskList.swift -o build/parser-tests
./build/parser-tests
rm -f build/parser-tests
sh Tests/LidTests.sh

swiftc -O Tools/MakeIcon.swift Sources/DisplayArt.swift -o build/make-icon
./build/make-icon "$APP/Contents/Resources/AppIcon.icns"
./build/make-icon --previews build/previews
sips -z 256 256 build/previews/icon-1024.png --out Resources/icon-256.png >/dev/null
rm -f build/make-icon

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/lid.sh "$APP/Contents/Resources/lid.sh"
chmod 755 "$APP/Contents/Resources/lid.sh"

SOURCES="Sources/main.swift Sources/AppDelegate.swift Sources/AppModel.swift Sources/PanelController.swift Sources/PanelView.swift Sources/TaskList.swift Sources/DisplayArt.swift Sources/SessionText.swift Sources/LidHelper.swift Sources/Assertions.swift"
TMP="$(mktemp -d)"
ARCHS=""

if swiftc -O -framework IOKit -framework ServiceManagement -framework LocalAuthentication -target arm64-apple-macos13 $SOURCES -o "$TMP/arm64"; then
	ARCHS="$ARCHS $TMP/arm64"
fi
if swiftc -O -framework IOKit -framework ServiceManagement -framework LocalAuthentication -target x86_64-apple-macos13 $SOURCES -o "$TMP/x86_64"; then
	ARCHS="$ARCHS $TMP/x86_64"
fi

if [ -z "$ARCHS" ]; then
	echo "No se pudo compilar para ninguna arquitectura." >&2
	exit 1
fi

# shellcheck disable=SC2086
lipo -create $ARCHS -output "$APP/Contents/MacOS/AlOndisplay"
rm -rf "$TMP"
chmod 755 "$APP/Contents/MacOS/AlOndisplay"

codesign --force --sign - "$APP" >/dev/null 2>&1 || true

if [ "${1:-}" = "--zip" ]; then
	rm -f AlOndisplay.zip
	ditto -c -k --keepParent "$APP" AlOndisplay.zip
	echo "Listo: $APP y AlOndisplay.zip"
else
	echo "Listo: $APP"
fi
