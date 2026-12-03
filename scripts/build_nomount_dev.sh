#!/usr/bin/env bash

set -euo pipefail

OUT_DIR="${1:-nomount-module}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

clone_retry() {
  local url="$1" dest="$2"
  shift 2
  local attempt
  for attempt in 1 2 3; do
    rm -rf "$dest"
    if git clone "$url" "$dest" "$@"; then
      return 0
    fi
    echo "Clone failed for $url (attempt $attempt/3); retrying..." >&2
    [ "$attempt" -lt 3 ] && sleep $((attempt * 5))
  done
  return 1
}

echo "Cloning NoMount (dev branch)..."
clone_retry "https://github.com/maxsteeel/nomount.git" "$WORK_DIR/nomount" -b dev

SHORT_HASH=$(git -C "$WORK_DIR/nomount" rev-parse --short HEAD)
FULL_HASH=$(git -C "$WORK_DIR/nomount" rev-parse HEAD)
COMMIT_COUNT=$(git -C "$WORK_DIR/nomount" rev-list --count HEAD)
echo "NoMount dev HEAD: $FULL_HASH (count $COMMIT_COUNT)"

SSTRIP=""
if curl -fsSL --retry 2 --max-time 60 \
  "https://distfiles.gentoo.org/distfiles/1e/ELFkickers-3.2.tar.gz" \
  | tar -xz -C "$WORK_DIR" \
  && make -C "$WORK_DIR/ELFkickers-3.2" sstrip >/dev/null 2>&1 \
  && [ -x "$WORK_DIR/ELFkickers-3.2/sstrip/sstrip" ]; then
  SSTRIP="$WORK_DIR/ELFkickers-3.2/sstrip/sstrip"
else
  echo "::warning::sstrip build skipped; continuing without sstrip"
fi

mkdir -p "$WORK_DIR/bin"
echo "Compiling nm via zig cc..."
(
  cd "$WORK_DIR/nomount/userspace/src"
  zig cc -target aarch64-linux -Oz -Xclang -Oz -mcmodel=tiny -static -ffreestanding -flto \
    -fno-ident -fno-unwind-tables -fno-asynchronous-unwind-tables \
    -Wl,--gc-sections,-z,norelro -mllvm -enable-machine-outliner=always \
    nm.c -o "$WORK_DIR/bin/nm-arm64"
  zig cc -target arm-linux -Oz -Xclang -Oz -static -ffreestanding -flto \
    -ffunction-sections -fdata-sections -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -fno-ident -Wl,--gc-sections,-z,norelro \
    nm.c -o "$WORK_DIR/bin/nm-arm"
  zig cc -target x86_64-linux -Oz -Xclang -Oz -static -ffreestanding -flto \
    -ffunction-sections -fdata-sections -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -fno-ident -Wl,--gc-sections,-z,norelro \
    nm.c -o "$WORK_DIR/bin/nm-x86_64"
)

echo "Compiling lkmloader via zig cc..."
clone_retry "https://github.com/maxsteeel/lkmloader.git" "$WORK_DIR/lkmloader" --depth=1
(
  cd "$WORK_DIR/lkmloader"
  make TARGET=aarch64
  make TARGET=arm
  make TARGET=x86_64
  mv lkmloader-* "$WORK_DIR/bin/"
)

if [ -n "$SSTRIP" ]; then
  "$SSTRIP" -z "$WORK_DIR"/bin/nm-* "$WORK_DIR"/bin/lkmloader-*
fi
ls -lh "$WORK_DIR"/bin/

rm -rf "$OUT_DIR"
cp -a "$WORK_DIR/nomount/module" "$OUT_DIR"
mkdir -p "$OUT_DIR/bin" "$OUT_DIR/lkm"
mv "$WORK_DIR"/bin/* "$OUT_DIR/bin/"

sed -i 's/\r$//' "$OUT_DIR/module.prop"
BASE_VERSION=$(sed -n 's/^version=//p' "$OUT_DIR/module.prop" | tr -d '\r ')
[ -n "$BASE_VERSION" ] || BASE_VERSION="v2.3.1"
sed -i "s/^versionCode=.*/versionCode=${COMMIT_COUNT}/" "$OUT_DIR/module.prop"
sed -i "s/^version=\(.*\)/version=\1 (${COMMIT_COUNT}-${SHORT_HASH}-dev)/" "$OUT_DIR/module.prop"

for f in "$OUT_DIR"/webroot/locales/*.json; do
  [ -f "$f" ] || continue
  jq -c . "$f" > "$f.tmp" && mv "$f.tmp" "$f"
done

if curl -fsSL --retry 3 --max-time 60 \
  "https://registry.npmjs.org/@esbuild/linux-x64/-/linux-x64-0.28.2.tgz" \
  | tar -xz -C "$WORK_DIR" --strip-components=2 package/bin/esbuild \
  && [ -x "$WORK_DIR/esbuild" ]; then
  if [ -f "$WORK_DIR/nomount/module/webroot/index.js" ]; then
    "$WORK_DIR/esbuild" "$WORK_DIR/nomount/module/webroot/index.js" \
      --bundle --format=esm --minify --charset=utf8 \
      --outfile="$OUT_DIR/webroot/index.js"
  fi
  if [ -f "$WORK_DIR/nomount/module/webroot/styles.css" ]; then
    "$WORK_DIR/esbuild" "$WORK_DIR/nomount/module/webroot/styles.css" \
      --minify --outfile="$OUT_DIR/webroot/styles.css"
  fi
  if [ -f "$WORK_DIR/nomount/module/webroot/index.html" ]; then
    tr '\n' ' ' < "$WORK_DIR/nomount/module/webroot/index.html" \
      | sed 's/  */ /g' | sed 's/> </></g' > "$OUT_DIR/webroot/index.html"
  fi
else
  echo "::warning::esbuild download failed; keeping unminified webroot assets"
fi

[ -f "$OUT_DIR/module.prop" ] || { echo "::error::NoMount module is missing module.prop"; exit 1; }
[ -f "$OUT_DIR/bin/nm-arm64" ] || { echo "::error::NoMount module is missing bin/nm-arm64"; exit 1; }

VERSION_TAG="${BASE_VERSION}-dev-${SHORT_HASH}-${COMMIT_COUNT}"
echo "Built NoMount dev module: NoMount-${VERSION_TAG}"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "name=${VERSION_TAG//\//-}"
    echo "commit=${FULL_HASH}"
  } >> "$GITHUB_OUTPUT"
fi
