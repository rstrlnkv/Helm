#!/bin/bash
# The stub always exits before rewriting, signing or installing anything.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/Scripts"
cp "$(dirname "$0")/package-dev.sh" "$tmp/Scripts/"
cat >"$tmp/Scripts/package-app.sh" <<'STUB'
[[ ${HELM_LOCAL_DEV:-} == 1 ]] || exit 18
printf '%s %s\n' "$HELM_CHANNEL" "$TMPDIR" >>"$RECORD"
exit 19
STUB
export RECORD="$tmp/records" TMPDIR="$tmp"
unset HELM_RELEASE_REGISTER HELM_RELEASE_REQUEST
for arg in HELM_RELEASE_REGISTER=x HELM_RELEASE_REQUEST=x HELM_RELEASE_REQUEST=; do
  if env "$arg" bash "$tmp/Scripts/package-dev.sh" --no-launch >"$tmp/log" 2>&1; then exit 1; fi
  [[ ! -e $RECORD ]] || { echo "Dev invoked packaging with $arg"; exit 1; }
  grep -q 'release inputs' "$tmp/log"
done
for i in 1 2; do
  bash "$tmp/Scripts/package-dev.sh" --no-launch && exit 1 || [[ $? == 19 ]]
done
[[ $(grep -c '^DEV ' "$RECORD") == 2 && $(sort -u "$RECORD" | wc -l) == 2 ]]
echo 'PASS: local Dev never invokes the allocator and owns its staging directory'
