#!/usr/bin/env bash

set -euo pipefail

KSU_DIR="${1:-KernelSU}"
MANIFEST_URL="https://cnb.cool/sukisu-nova/Release/-/git/raw/manager-ci/manifest.json"

fail() {
  echo "::error::$1" >&2
  exit 1
}

[ -d "$KSU_DIR/.git" ] || fail "KernelSU checkout not found: $KSU_DIR"

echo "Fetching SukiSU-Nova manager-ci manifest..."
RELEASE=""
for ATTEMPT in 1 2 3; do
  RELEASE=$(curl -fsSL --retry 3 --max-time 60 "$MANIFEST_URL") && [ -n "$RELEASE" ] && break
  echo "Manifest download failed, retrying ($ATTEMPT/3)..."
  RELEASE=""
  sleep 5
done
[ -n "$RELEASE" ] || fail "Unable to download the SukiSU-Nova manager-ci manifest"

TAG=$(printf '%s' "$RELEASE" | jq -r '.tag_name // empty')
ASSETS=$(printf '%s' "$RELEASE" | jq -r '
  [ .assets[]?
    | select(.name | test("release\\.apk$"; "i"))
    | select(.name | test("(?i)debug|spoofed") | not) ]
  | sort_by(if (.name | test("(?i)universal")) then 0
            elif (.name | test("(?i)arm64-v8a")) then 1 else 2 end)
  | .[] | [.name, .browser_download_url] | @tsv
')
[ -n "$ASSETS" ] || fail "SukiSU-Nova $TAG does not contain a manager APK"

IFS=$'\t' read -r APK_NAME _ <<< "$(printf '%s\n' "$ASSETS" | head -n 1)"
APK_NAME="${APK_NAME%$'\r'}"
if [[ "$APK_NAME" =~ _([0-9]+)(-(arm64-v8a|armeabi-v7a|armv7|riscv64|x86_64|x86|universal))?-release\.apk$ ]]; then
  VERSION="${BASH_REMATCH[1]}"
else
  fail "Unable to parse the SukiSU-Nova manager version from: $APK_NAME"
fi

COMMIT=""
TARGET_COUNT=$((VERSION - 30000 - 996))
if [ "$TARGET_COUNT" -gt 0 ]; then
  mapfile -t FIRST_PARENT < <(git -C "$KSU_DIR" rev-list --first-parent origin/main 2>/dev/null || true)
  if [ "${#FIRST_PARENT[@]}" -gt 0 ]; then
    LO=0
    HI=$((${#FIRST_PARENT[@]} - 1))
    while [ "$LO" -le "$HI" ]; do
      MID=$(( (LO + HI) / 2 ))
      CAND="${FIRST_PARENT[$MID]}"
      N=$(git -C "$KSU_DIR" rev-list --count "$CAND" 2>/dev/null || echo 0)
      if [ "$N" -eq "$TARGET_COUNT" ]; then
        COMMIT="$CAND"
        break
      fi
      if [ "$N" -gt "$TARGET_COUNT" ]; then
        LO=$((MID + 1))
      else
        HI=$((MID - 1))
      fi
    done
  fi
fi
if [ -z "$COMMIT" ]; then
  echo "::warning::Could not match manager version $VERSION to a main commit; the kernel will follow main HEAD"
fi

mkdir -p manager-artifacts
while IFS=$'\t' read -r NAME URL; do
  NAME="${NAME%$'\r'}"
  URL="${URL%$'\r'}"
  curl -fsSL --retry 3 --max-time 300 -o "manager-artifacts/$(basename "$NAME")" "$URL"
done <<< "$ASSETS"

echo "SukiSU-Nova $TAG: manager $VERSION, kernel version commit ${COMMIT:-unpinned}"
{
  echo "managerVer=$VERSION"
  echo "ksuCommit=$COMMIT"
} >> "$GITHUB_OUTPUT"
