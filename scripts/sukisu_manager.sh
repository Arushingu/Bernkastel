#!/usr/bin/env bash

set -euo pipefail

KSU_DIR="${1:-KernelSU}"
MANIFEST_URLS=(
  "https://codeberg.org/api/v1/repos/zako_nya/SukiSU/releases/tags/manager-ci"
  "https://git.zako.shirkneko.top:20004/api/v1/repos/shirkneko/SukiSU/releases/tags/manager-ci"
  "https://codeberg.org/api/v1/repos/ShirkNeko/SukiSU/releases/tags/manager-ci"
)

fail() {
  echo "::warning::$1" >&2
  exit 1
}

fetch_release_json() {
  local url="$1" attempt body http_code
  for attempt in 1 2 3; do
    body=$(curl -sSL --http1.1 --connect-timeout 20 --max-time 30 -w $'\n%{http_code}' "$url" 2>/dev/null) || {
      echo "  request failed for $url (attempt $attempt/3)" >&2
      [ "$attempt" -lt 3 ] && sleep $((attempt * 3))
      continue
    }
    http_code="${body##*$'\n'}"
    body="${body%$'\n'*}"
    if [ "$http_code" = "200" ] && [ -n "$body" ]; then
      printf '%s' "$body"
      return 0
    fi
    echo "  $url returned HTTP $http_code" >&2
    case "$http_code" in
      401|403|404|410) return 1 ;;
    esac
    [ "$attempt" -lt 3 ] && sleep $((attempt * 3))
  done
  return 1
}

download_apk() {
  local url="$1" dest="$2" attempt
  for attempt in 1 2 3 4 5; do
    rm -f "$dest"
    if curl -fsSL --http1.1 --retry 3 --retry-delay 5 --retry-all-errors \
      --connect-timeout 30 --speed-limit 1024 --speed-time 30 --max-time 300 \
      -o "$dest" "$url" \
      && [ -s "$dest" ] && unzip -t "$dest" >/dev/null 2>&1; then
      return 0
    fi
    echo "  download failed for $(basename "$dest") (attempt $attempt/5); retrying..." >&2
    rm -f "$dest"
    [ "$attempt" -lt 5 ] && sleep $((attempt * 5))
  done
  return 1
}

[ -d "$KSU_DIR/.git" ] || fail "KernelSU checkout not found: $KSU_DIR"

echo "Fetching SukiSU-Nova manager-ci metadata..."
TAG=""
ASSETS=""
SOURCE_URL=""
for URL in "${MANIFEST_URLS[@]}"; do
  echo "Checking $URL..."
  RELEASE=$(fetch_release_json "$URL") || continue
  CAND_TAG=$(printf '%s' "$RELEASE" | jq -r '.tag_name // empty' 2>/dev/null || true)
  CAND_ASSETS=$(printf '%s' "$RELEASE" | jq -r '
    [ .assets[]?
      | select(.name | test("release\\.apk$"; "i"))
      | select(.name | test("(?i)debug|spoofed") | not) ]
    | sort_by(if (.name | test("(?i)universal")) then 0
              elif (.name | test("(?i)arm64-v8a")) then 1 else 2 end)
    | .[] | [.name, .browser_download_url] | @tsv
  ' 2>/dev/null || true)
  if [ -n "$CAND_ASSETS" ]; then
    TAG="${CAND_TAG:-manager-ci}"
    ASSETS="$CAND_ASSETS"
    SOURCE_URL="$URL"
    break
  fi
  echo "  no release APK assets found in $URL" >&2
done
[ -n "$ASSETS" ] || fail "Unable to fetch a SukiSU-Nova manager-ci APK from any source; continuing without manager APK"
echo "Using manager-ci metadata from $SOURCE_URL"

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
  DEST="manager-artifacts/$(basename "$NAME")"
  echo "Downloading $(basename "$NAME")..."
  download_apk "$URL" "$DEST" || fail "Failed to download SukiSU-Nova APK: $(basename "$NAME")"
done <<< "$ASSETS"

echo "SukiSU-Nova $TAG: manager $VERSION, kernel version commit ${COMMIT:-unpinned}"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "managerVer=$VERSION"
    echo "ksuCommit=$COMMIT"
  } >> "$GITHUB_OUTPUT"
fi
