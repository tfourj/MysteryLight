#!/bin/sh
# Builds an unsigned MysteryLight .ipa into build/. The app and the tunnel are ad hoc signed with
# their entitlements, so signing tools see that they need Network Extension and the App Group.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
ARCHIVE="$BUILD/MysteryLight.xcarchive"

REF="$(git -C "$ROOT" tag --points-at HEAD --sort=-v:refname | head -n 1)"
[ -n "$REF" ] || REF="$(git -C "$ROOT" rev-parse --short HEAD)"
IPA="$BUILD/MysteryLight-$REF.ipa"

if [ ! -d "$ROOT/Frameworks/MysteriumCore.xcframework" ]; then
	"$ROOT/scripts/build-core.sh"
fi

rm -rf "$BUILD"
mkdir -p "$BUILD"

xcodebuild archive \
	-project "$ROOT/MysteryLight.xcodeproj" \
	-scheme MysteryLight \
	-configuration Release \
	-destination "generic/platform=iOS" \
	-archivePath "$ARCHIVE" \
	ARCHS=arm64 \
	CODE_SIGN_IDENTITY="" \
	CODE_SIGNING_REQUIRED=NO \
	CODE_SIGNING_ALLOWED=NO

APP="$ARCHIVE/Products/Applications/MysteryLight.app"
APPEX="$APP/PlugIns/MysteryLightTunnel.appex"
if [ ! -d "$APPEX" ]; then
	echo "Missing $APPEX" >&2
	exit 1
fi

# Fill in the team prefix the way a signed build would.
TEAM="$(sed -n 's/.*"DEVELOPMENT_TEAM": "\([A-Z0-9]*\)".*/\1/p' "$ROOT/MysteryLight.xcodeproj/project.xcproj" | head -n 1)"
entitlements() {
	sed "s/\$(AppIdentifierPrefix)/$TEAM./" "$ROOT/Config/$1.entitlements" > "$BUILD/$1.entitlements"
	echo "$BUILD/$1.entitlements"
}

if [ -d "$APP/Frameworks" ]; then
	find "$APP/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -exec codesign -f -s - {} \;
fi
codesign -f -s - --entitlements "$(entitlements MysteryLightTunnel)" "$APPEX"
codesign -f -s - --entitlements "$(entitlements MysteryLight)" "$APP"

mkdir -p "$BUILD/Payload"
cp -R "$APP" "$BUILD/Payload/"
(cd "$BUILD" && zip -qry "$IPA" Payload)
rm -rf "$BUILD/Payload"

echo "Built $IPA"
