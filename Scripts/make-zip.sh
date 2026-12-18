#!/bin/bash
set -euo pipefail

# Builds a distributable .zip of the signed Helm.app that Scripts/package-app.sh
# stages under $TMPDIR, for the in-app updater (self-downloaded zips
# carry no com.apple.quarantine, so no Gatekeeper prompt). Run package-app.sh first.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

source "$SCRIPT_DIR/staged-bundle.sh"
ZIP="$OUTPUT_DIR/Helm-$VERSION.zip"
if ! CHANNEL="$(/usr/libexec/PlistBuddy -c 'Print :HelmChannel' "$APP_DIR/Contents/Info.plist" 2>/dev/null)"; then
  [[ -z ${HELM_RELEASE_REQUEST:-} ]] || { echo 'Missing reserved channel.' >&2; exit 1; }
  CHANNEL="none (bundle predates the key)"
fi
echo "==> Channel: $CHANNEL"

echo "==> Zipping $ZIP"
if [[ $CHANNEL == RC ]]; then
  [[ -n ${HELM_RELEASE_REQUEST:-} ]] || { echo 'Missing RC request.' >&2; exit 1; }
  mkdir "$STAGE_DIR/.rc-zip-started" || { echo 'RC archive already attempted. Preserve the original bytes.' >&2; exit 1; }
  [[ ! -e $ZIP && ! -L $ZIP ]] || { echo 'Refusing to overwrite an RC archive.' >&2; exit 1; }
else
  rm -f "$ZIP"
fi
# ditto --keepParent so the archive contains Helm.app at its root, and preserves
# the ad-hoc code signature + extended attributes.
/usr/bin/ditto -c -k --keepParent "$APP_DIR" "$ZIP"

if [[ -n ${HELM_RELEASE_REQUEST:-} ]]; then
  python3 "$SCRIPT_DIR/release-stage.py" "$STAGE_DIR" "$HELM_RELEASE_REQUEST"
fi
echo "==> Done"
ls -lh "$ZIP"

# The line the release notes must carry: the in-app updater refuses to install
# an asset silently unless the release publishes its digest, and refuses
# outright if the bytes disagree.
echo
echo "Add this line to the release notes:"
echo "sha256 $(basename "$ZIP") $(/usr/bin/shasum -a 256 "$ZIP" | cut -d" " -f1)"
