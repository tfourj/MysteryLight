#!/bin/sh
# Fetches the pinned Mysterium node source into core/.node and applies core/patches.
set -eu

NODE_REPO="https://github.com/mysteriumnetwork/node.git"
NODE_COMMIT="875b8223044f9a5738d6b5898700992e5785d1bf"
NODE_VERSION="1.43.9"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/core/.node"
STAMP="$DEST/.mysterylight-pin"

patch_hash() {
	cat "$ROOT"/core/patches/*.patch | shasum | cut -d' ' -f1
}

WANT="$NODE_COMMIT $(patch_hash)"
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ]; then
	exit 0
fi

echo "Fetching mysterium node $NODE_COMMIT"
rm -rf "$DEST"
mkdir -p "$DEST"
git -C "$DEST" init -q
git -C "$DEST" remote add origin "$NODE_REPO"
git -C "$DEST" fetch -q --depth 1 origin "$NODE_COMMIT"
git -C "$DEST" checkout -q FETCH_HEAD

for p in "$ROOT"/core/patches/*.patch; do
	echo "Applying $(basename "$p")"
	git -C "$DEST" apply "$p"
done

echo "$WANT" > "$STAMP"
