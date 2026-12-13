#!/bin/sh
# Builds Frameworks/MysteriumCore.xcframework from core/mlcore for iOS devices and the arm64 simulator.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Frameworks/MysteriumCore.xcframework"

"$ROOT/scripts/fetch-node.sh"
NODE_VERSION="$(sed -n 's/^NODE_VERSION="\(.*\)"$/\1/p' "$ROOT/scripts/fetch-node.sh")"

cd "$ROOT/core"
export PATH="$(go env GOPATH)/bin:$PATH"
if ! command -v gobind >/dev/null 2>&1; then
	go install golang.org/x/mobile/cmd/gobind
fi

mkdir -p "$ROOT/Frameworks"
rm -rf "$OUT"

go tool gomobile bind \
	-target ios/arm64,iossimulator/arm64 \
	-iosversion 18.0 \
	-trimpath \
	-ldflags "-s -w -X github.com/mysteriumnetwork/node/metadata.Version=$NODE_VERSION" \
	-o "$OUT" \
	./mlcore

echo "Built $OUT"
