#!/usr/bin/env bash
# Stage the MacRemote.app resource layout used by script/build_and_run.sh and
# script/package_release.sh into an Xcode build product.
#
# Reads Xcode build settings from the environment. Safe to source: the work
# runs only when this file is executed.
set -euo pipefail

# Loose files copied to Contents/Resources. Same set as package_release.sh,
# plus LICENSE from that script. AppIcon.icon is icon source and stays out.
LOOSE_RESOURCES=(
  AppIcon.icns
  Assets.car
  Favicon.ico
  Favicon.png
  MacRemoteConnectorIcon.png
  MacRemoteConnectorIcon128.png
  MacRemoteConnectorIcon256.png
  MacRemoteConnectorIcon64.png
)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

copy_required() {
  local src="$1"
  local dest="$2"
  if [[ -d "$src" ]]; then
    [[ -n "$(/bin/ls -A "$src")" ]] || {
      echo "stage_xcode_resources: empty directory: $src" >&2
      exit 1
    }
  elif [[ ! -s "$src" ]]; then
    echo "stage_xcode_resources: missing or empty: $src" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$dest")"
  /usr/bin/ditto "$src" "$dest"
}

write_module_plist() {
  local plist="$1"
  cat >"$plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleIdentifier</key>
  <string>com.macstories.MacRemote.resources</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MacRemote_MacRemote</string>
  <key>CFBundlePackageType</key>
  <string>BNDL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>CFBundleVersion</key>
  <string>1</string>
</dict>
</plist>
PLIST
}

set_plist_string() {
  local plist="$1"
  local key="$2"
  local value="$3"
  if /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Set :$key $value" "$plist"
  else
    /usr/libexec/PlistBuddy -c "Add :$key string $value" "$plist"
  fi
}

stage_module_bundle() {
  local resources="$1"
  local bundle="$resources/MacRemote_MacRemote.bundle"
  local module_resources="$bundle/Contents/Resources"

  rm -rf "$bundle"
  mkdir -p "$module_resources"
  write_module_plist "$bundle/Contents/Info.plist"

  copy_required "$ROOT/Shaders/default.metallib" "$module_resources/default.metallib"
  copy_required "$ROOT/Widget/MacRemoteWidget.html" "$module_resources/MacRemoteWidget.html"
  copy_required "$ROOT/Resources/ConnectedAppIcons" "$module_resources/ConnectedAppIcons"
  copy_required "$ROOT/Resources/Skills" "$module_resources/Skills"

  local relative
  for relative in \
    default.metallib \
    MacRemoteWidget.html \
    Skills/macremote/SKILL.md \
    ConnectedAppIcons/MANIFEST.json \
    ConnectedAppIcons/THIRD-PARTY-NOTICES.md
  do
    [[ -s "$module_resources/$relative" ]] || {
      echo "stage_xcode_resources: module resource missing: $relative" >&2
      exit 1
    }
  done
}

stage_loose_resources() {
  local resources="$1"
  local name
  for name in "${LOOSE_RESOURCES[@]}"; do
    copy_required "$ROOT/Resources/$name" "$resources/$name"
  done
  copy_required "$ROOT/LICENSE" "$resources/LICENSE"
}

stamp_app_plist() {
  local info="$1"
  [[ -f "$info" ]] || {
    echo "stage_xcode_resources: Info.plist missing: $info" >&2
    exit 1
  }
  local configuration
  configuration="$(printf '%s' "${CONFIGURATION:-debug}" | tr '[:upper:]' '[:lower:]')"
  set_plist_string "$info" MacRemoteBuildConfiguration "$configuration"

  local revision
  revision="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
  if [[ "$revision" =~ ^[0-9a-f]{40}$ ]]; then
    set_plist_string "$info" MacRemoteSourceRevision "$revision"
  fi
}

reject_unshipped_files() {
  local resources="$1"
  if [[ -d "$resources/AppIcon.icon" || -d "$resources/MacRemote_MacRemote.bundle/Contents/Resources/test" ]]; then
    echo "stage_xcode_resources: refusing to stage icon source or Widget/test" >&2
    exit 1
  fi
  if /usr/bin/find "$resources" -name cloudflared -print -quit | /usr/bin/grep -q .; then
    echo "stage_xcode_resources: refusing to stage the managed helper" >&2
    exit 1
  fi
  if /usr/bin/find "$resources" -name '.DS_Store' -print -quit | /usr/bin/grep -q .; then
    /usr/bin/find "$resources" -name '.DS_Store' -delete
  fi
}

main() {
  [[ -n "${TARGET_BUILD_DIR:-}" && -n "${UNLOCALIZED_RESOURCES_FOLDER_PATH:-}" ]] || {
    echo "stage_xcode_resources: run from an Xcode build of the app or unit tests" >&2
    exit 1
  }
  local resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
  mkdir -p "$resources"

  stage_module_bundle "$resources"
  case "${FULL_PRODUCT_NAME:-}" in
    *.app)
      stage_loose_resources "$resources"
      stamp_app_plist "$TARGET_BUILD_DIR/${INFOPLIST_PATH:?}"
      ;;
    *.xctest)
      ;;
    *)
      echo "stage_xcode_resources: unsupported product ${FULL_PRODUCT_NAME:-}" >&2
      exit 1
      ;;
  esac

  reject_unshipped_files "$resources"
  if [[ -n "${FULL_PRODUCT_NAME:-}" && -d "$TARGET_BUILD_DIR/$FULL_PRODUCT_NAME" ]]; then
    /usr/bin/xattr -cr "$TARGET_BUILD_DIR/$FULL_PRODUCT_NAME"
  fi
  echo "stage_xcode_resources: staged $resources"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main
fi
