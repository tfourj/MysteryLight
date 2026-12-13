#!/bin/sh
# Writes the commit into the built Info.plist. A build of a commit tagged v* is final and shows no commit.
set -e

PLIST_PATH="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"

if [ ! -f "$PLIST_PATH" ]; then
  echo "error: Info.plist not found at $PLIST_PATH"
  exit 1
fi

GIT_COMMIT_ID=$(git -C "$PROJECT_DIR" rev-parse --short=7 HEAD 2>/dev/null || echo "unknown")

APP_FINAL=false
if [ -n "$(git -C "$PROJECT_DIR" tag --points-at HEAD --list 'v*' 2>/dev/null)" ]; then
  APP_FINAL=true
fi

set_plist_value() {
  /usr/libexec/PlistBuddy -c "Delete :$1" "$PLIST_PATH" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :$1 $2 $3" "$PLIST_PATH"
}

set_plist_value GIT_COMMIT_ID string "$GIT_COMMIT_ID"
set_plist_value APP_FINAL bool "$APP_FINAL"

if [ -n "${SCRIPT_OUTPUT_FILE_0:-}" ]; then
  touch "$SCRIPT_OUTPUT_FILE_0"
fi

echo "Updated build metadata: GIT_COMMIT_ID=$GIT_COMMIT_ID APP_FINAL=$APP_FINAL"
