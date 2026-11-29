#!/usr/bin/env bash

set -euo pipefail

KSU_DIR="${1:-KernelSU}"
BRAND="Bernkastel"

[ -d "$KSU_DIR" ] || {
  echo "::error::KernelSU directory not found: $KSU_DIR" >&2
  exit 1
}

VERSION_MK="$KSU_DIR/kernel/kbuild-config/version.mk"
if [ -f "$VERSION_MK" ]; then
  if grep -q '^KSU_BUILD_REF[[:space:]]*:=' "$VERSION_MK"; then
    sed -i -E "s|^KSU_BUILD_REF[[:space:]]*:=.*|KSU_BUILD_REF := $BRAND|" "$VERSION_MK"
  elif grep -q '^KSU_VERSION_FULL[[:space:]]*:=' "$VERSION_MK"; then
    sed -i "/^KSU_VERSION_FULL[[:space:]]*:=/i KSU_BUILD_REF := $BRAND" "$VERSION_MK"
  else
    printf '\nKSU_BUILD_REF := %s\n' "$BRAND" >> "$VERSION_MK"
  fi
  grep -q "^KSU_BUILD_REF[[:space:]]*:=[[:space:]]*$BRAND$" "$VERSION_MK" || {
    echo "::error::Failed to set KSU_BUILD_REF in $VERSION_MK" >&2
    exit 1
  }
  echo "[+] SukiSU-Nova display name set to @$BRAND (version.mk)"
  exit 0
fi

for f in "$KSU_DIR/kernel/Kbuild" "$KSU_DIR/kernel/Makefile"; do
  [ -f "$f" ] || continue
  if grep -q '@$(call git_branch)' "$f"; then
    sed -i "s|@\$(call git_branch)|@$BRAND|g" "$f"
  fi
  if ! grep -q "@$BRAND" "$f"; then
    if grep -q '^KSU_VERSION_FULL[[:space:]]*:=' "$f"; then
      sed -i "/^KSU_VERSION_FULL[[:space:]]*:=/i KSU_BUILD_REF := $BRAND" "$f"
    else
      printf '\nKSU_BUILD_REF := %s\n' "$BRAND" >> "$f"
    fi
  fi
  echo "[+] SukiSU-Nova display name set to @$BRAND ($(basename "$f"))"
  exit 0
done

echo "::warning::SukiSU-Nova version source not found; leaving the display name unchanged"
