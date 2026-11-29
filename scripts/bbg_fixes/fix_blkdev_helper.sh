#!/usr/bin/env bash

set -eo pipefail

KERNEL_SRC="${1:-common}"
BBG_C="$KERNEL_SRC/security/baseband-guard/blkdev_helper.c"

if [ ! -f "$BBG_C" ]; then
  echo "BBG blkdev_helper.c not present ($BBG_C); skipping"
  exit 0
fi

if ! grep -q 'blkdev_get_no_open' "$BBG_C"; then
  echo "BBG blkdev_helper.c needs no fix (no blkdev_get_no_open call)"
  exit 0
fi

if grep -q 'BBG_BLKDEV_COMPAT_DONE' "$BBG_C"; then
  echo "BBG blkdev_helper.c is already patched; skipping"
  exit 0
fi

if grep -q 'blkdev_get_no_open' "$KERNEL_SRC/include/linux/blkdev.h" 2>/dev/null; then
  echo "BBG blkdev_helper.c needs no fix (public declaration)"
  exit 0
fi

if grep -q 'blkdev_get_no_open(dev_t dev, bool' "$KERNEL_SRC/block/blk.h" 2>/dev/null; then
  NEW_CALL='bdev = blkdev_get_no_open(dev, true);'
elif grep -q 'blkdev_get_no_open(dev_t dev)' "$KERNEL_SRC/block/blk.h" 2>/dev/null; then
  NEW_CALL='bdev = blkdev_get_no_open(dev);'
else
  echo "block/blk.h has no blkdev_get_no_open declaration; skipping (upstream BBG layout changed)"
  exit 0
fi

echo "BBG: blkdev_get_no_open is in block/blk.h; adding include and adapting the call"

if ! grep -q '#include "blk.h"' "$BBG_C"; then
  sed -i 's|#include <linux/blkdev.h>|#include <linux/blkdev.h>\n#include "blk.h"|' "$BBG_C"
fi
sed -i "s|bdev = blkdev_get_no_open(dev);|$NEW_CALL|" "$BBG_C"
sed -i '1i /* BBG_BLKDEV_COMPAT_DONE */' "$BBG_C"

echo "BBG blkdev_helper.c compatibility fix complete"
