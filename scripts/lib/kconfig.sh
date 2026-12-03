#!/usr/bin/env bash
# Shared kernel defconfig and idempotent patch helpers used by build.yml.
# Callers must export DEFCONFIG pointing to the target defconfig file.

kconfig_set() {
  local key="$1" value="$2"
  if grep -q "^${key}=" "$DEFCONFIG"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$DEFCONFIG"
  elif grep -q "^# ${key} is not set$" "$DEFCONFIG"; then
    sed -i "s|^# ${key} is not set$|${key}=${value}|" "$DEFCONFIG"
  else
    echo "${key}=${value}" >> "$DEFCONFIG"
  fi
}

kconfig_unset() {
  local key="$1"
  if grep -q "^${key}=" "$DEFCONFIG"; then
    sed -i "s|^${key}=.*|# ${key} is not set|" "$DEFCONFIG"
  elif ! grep -q "^# ${key} is not set$" "$DEFCONFIG"; then
    echo "# ${key} is not set" >> "$DEFCONFIG"
  fi
}

kconfig_is_defined() {
  local name="${1#CONFIG_}"
  grep -RqsE --include='Kconfig*' "^[[:space:]]*(menuconfig|config)[[:space:]]+${name}$" .
}

kconfig_enable_if_defined() {
  if kconfig_is_defined "$1"; then
    kconfig_set "$1" y
  fi
}

# Apply a patch once with --forward, treating an existing marker as already applied.
apply_patch_once() {
  local patch_file="$1" marker_file="$2" marker_pattern="$3" label="$4"
  [ -f "$patch_file" ] || {
    echo "::error::${label} patch not found: ${patch_file}"
    return 1
  }
  if patch -p1 --dry-run --forward < "$patch_file" >/dev/null 2>&1; then
    patch -p1 --no-backup-if-mismatch < "$patch_file"
    echo "${label} applied"
  elif [ -f "$marker_file" ] && grep -Eq -- "$marker_pattern" "$marker_file" 2>/dev/null; then
    echo "${label} already applied"
  else
    echo "::error::${label} patch failed"
    return 1
  fi
}
