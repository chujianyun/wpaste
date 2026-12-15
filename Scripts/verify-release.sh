#!/bin/zsh
# 发布前校验：签名身份正确，且主程序和内嵌扩展都不带调试权限 get-task-allow。
# 用法：Scripts/verify-release.sh <WPaste.app 或 .dmg> [更多路径...]
set -euo pipefail

signing_identity=DC86852A3142B093C0D6EF89F9978BC63349E0AF
signing_requirement="identifier \"com.chujianyun.wpaste\" and anchor apple generic and certificate leaf = H\"${signing_identity}\""

verify_app() {
  local app="$1" label="$2" bundle entitlements
  codesign --verify --deep --strict -R "=${signing_requirement}" "${app}" || return 1

  for bundle in "${app}" "${app}"/Contents/PlugIns/*.appex(N); do
    entitlements="$(codesign --display --entitlements - --xml "${bundle}" 2>/dev/null)" || {
      echo "FAIL ${label}: cannot read entitlements of ${bundle:t}" >&2
      return 1
    }
    if [[ "${entitlements}" == *com.apple.security.get-task-allow* ]]; then
      echo "FAIL ${label}: ${bundle:t} contains get-task-allow (debug entitlement)" >&2
      return 1
    fi
  done
  echo "OK ${label}"
}

verify_dmg() {
  local dmg="$1" mount_point result=0
  hdiutil verify -quiet "${dmg}" || { echo "FAIL ${dmg}: invalid DMG" >&2; return 1; }
  mount_point="$(mktemp -d)"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "${mount_point}" "${dmg}" || return 1
  verify_app "${mount_point}/WPaste.app" "${dmg}" || result=1
  hdiutil detach -quiet "${mount_point}" && rmdir "${mount_point}"
  return ${result}
}

if (( $# == 0 )); then
  echo "Usage: ${0:t} <WPaste.app|WPaste.dmg>..." >&2
  exit 2
fi

failed=0
for target in "$@"; do
  case "${target}" in
    *.dmg) verify_dmg "${target}" || failed=1 ;;
    *) verify_app "${target}" "${target}" || failed=1 ;;
  esac
done
exit ${failed}
