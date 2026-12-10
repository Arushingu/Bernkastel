#!/usr/bin/env bash

set -euo pipefail

OUT_DIR="${1:-kpm-artifacts}"
ASSET_NAME="kpm-android16-6.12.ko"
MANIFEST_URLS=(
  "https://git.zako.shirkneko.top:20004/api/v1/repos/shirkneko/SukiSU_KernelPatch_patch/releases/tags/kpm-ci"
  "https://codeberg.org/api/v1/repos/ShirkNeko/SukiSU_KernelPatch_patch/releases/tags/kpm-ci"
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

download_file() {
  local url="$1" dest="$2" attempt
  for attempt in 1 2 3 4 5; do
    rm -f "$dest"
    if curl -fsSL --http1.1 --retry 3 --retry-delay 5 --retry-all-errors \
      --connect-timeout 30 --max-time 180 \
      -o "$dest" "$url" && [ -s "$dest" ]; then
      return 0
    fi
    echo "  download failed for $(basename "$dest") (attempt $attempt/5); retrying..." >&2
    rm -f "$dest"
    [ "$attempt" -lt 5 ] && sleep $((attempt * 5))
  done
  return 1
}

echo "Fetching SukiSU KPM ($ASSET_NAME) metadata..."
TAG=""
PUBLISHED=""
KO_URL=""
SUMS_URL=""
RELEASE_URL=""
for URL in "${MANIFEST_URLS[@]}"; do
  echo "Checking $URL..."
  RELEASE=$(fetch_release_json "$URL") || continue
  CAND_KO=$(printf '%s' "$RELEASE" | jq -r --arg n "$ASSET_NAME" \
    '.assets[]? | select(.name == $n) | .browser_download_url' 2>/dev/null | head -n1 || true)
  if [ -n "$CAND_KO" ]; then
    TAG=$(printf '%s' "$RELEASE" | jq -r '.tag_name // "kpm-ci"' 2>/dev/null || echo "kpm-ci")
    PUBLISHED=$(printf '%s' "$RELEASE" | jq -r '.published_at // .created_at // empty' 2>/dev/null | cut -c1-10 || true)
    SUMS_URL=$(printf '%s' "$RELEASE" | jq -r \
      '.assets[]? | select(.name == "SHA256SUMS") | .browser_download_url' 2>/dev/null | head -n1 || true)
    RELEASE_URL=$(printf '%s' "$RELEASE" | jq -r '.html_url // empty' 2>/dev/null || true)
    KO_URL="$CAND_KO"
    break
  fi
  echo "  $ASSET_NAME not found in $URL" >&2
done

[ -n "$KO_URL" ] || fail "Unable to resolve $ASSET_NAME from any KPM release mirror"

mkdir -p "$OUT_DIR"
DEST="$OUT_DIR/$ASSET_NAME"
echo "Downloading $ASSET_NAME..."
download_file "$KO_URL" "$DEST" || fail "Failed to download $ASSET_NAME"

ACTUAL_SHA=$(sha256sum "$DEST" | awk '{print $1}')
if [ -n "$SUMS_URL" ]; then
  TMP_SUMS=$(mktemp)
  trap 'rm -f "$TMP_SUMS"' EXIT
  if download_file "$SUMS_URL" "$TMP_SUMS"; then
    EXPECTED_SHA=$(awk -v f="$ASSET_NAME" '
      {
        name = $2
        sub(/^\*/, "", name)
        sub(/^\.\//, "", name)
        if (name == f) { print $1; exit }
      }
    ' "$TMP_SUMS")
    if [ -n "$EXPECTED_SHA" ]; then
      if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
        rm -f "$DEST"
        fail "SHA256 mismatch for $ASSET_NAME (expected $EXPECTED_SHA, got $ACTUAL_SHA)"
      fi
      echo "Verified $ASSET_NAME SHA256 against SHA256SUMS ($ACTUAL_SHA)"
    else
      echo "::warning::$ASSET_NAME entry not found in SHA256SUMS" >&2
    fi
  else
    echo "::warning::Could not download SHA256SUMS for $ASSET_NAME" >&2
  fi
fi

python3 - "$DEST" <<'PY' || { rm -f "$DEST"; fail "$ASSET_NAME is not a valid ARM64 relocatable ELF kernel module"; }
import struct, sys
with open(sys.argv[1], 'rb') as f:
    hdr = f.read(20)
if len(hdr) < 20 or hdr[:4] != b'\x7fELF':
    sys.exit(1)
ei_class, ei_data = hdr[4], hdr[5]
e_type, e_machine = struct.unpack('<HH', hdr[16:20])
# 64-bit little-endian ET_REL (1) EM_AARCH64 (183)
if ei_class != 2 or ei_data != 1 or e_type != 1 or e_machine != 183:
    sys.exit(1)
PY

echo "Fetched $ASSET_NAME (tag=$TAG, date=${PUBLISHED:-unknown}, sha256=$ACTUAL_SHA)"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "kpmTag=$TAG"
    echo "kpmDate=${PUBLISHED:-unknown}"
    echo "kpmSha256=$ACTUAL_SHA"
    [ -n "$RELEASE_URL" ] && echo "kpmUrl=$RELEASE_URL"
  } >> "$GITHUB_OUTPUT"
fi
