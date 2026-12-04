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

# Xcode stores the build-phase text in the generated project and runs a copy
# under DerivedData. BASH_SOURCE then points at that copy, not this file.
# SRCROOT is the checkout. Fall back to this file's directory when the script
# is executed from the repository (or sourced by the tests).
repository_root() {
  if [[ -n "${SRCROOT:-}" && -f "${SRCROOT}/Package.swift" ]]; then
    (cd "${SRCROOT}" && pwd)
    return
  fi
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -f "${script_dir}/../Package.swift" ]]; then
    (cd "${script_dir}/.." && pwd)
    return
  fi
  echo "stage_xcode_resources: cannot find the repository (SRCROOT=${SRCROOT:-unset})" >&2
  exit 1
}

ROOT="$(repository_root)"

copy_required() {
  local src="$1"
  local dest="$2"
  if [[ -d "$src" ]]; then
    [[ -n "$(/bin/ls -A "$src")" ]] || {
      echo "stage_xcode_resources: empty directory: $src" >&2
      exit 1
    }
  elif [[ ! -s "$src" ]]; then
    echo "stage_xcode_resources: missing or empty repository file: $src" >&2
    echo "stage_xcode_resources: repository root is $ROOT" >&2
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

# Packaging copies the committed metallib. Compile the .metal sources only
# when that file is absent, into DerivedData, using the same metal/metallib
# invocation as script/compile_shaders.sh.
stage_metallib() {
  local dest="$1"
  local committed="$ROOT/Shaders/default.metallib"
  if [[ -s "$committed" ]]; then
    copy_required "$committed" "$dest"
    return
  fi

  echo "stage_xcode_resources: $committed is missing; compiling Shaders/*.metal" >&2
  local output="${DERIVED_FILE_DIR:-${TMPDIR:-/tmp}}/MacRemote-default.metallib"
  compile_metallib "$output"
  copy_required "$output" "$dest"
}

find_metal_developer_dir() {
  local dir
  for dir in \
    "${DEVELOPER_DIR:-}" \
    "$(xcode-select -p 2>/dev/null || true)" \
    "/Applications/Xcode.app/Contents/Developer" \
    "/Applications/Xcode-beta.app/Contents/Developer"
  do
    [[ -n "$dir" ]] || continue
    if DEVELOPER_DIR="$dir" xcrun -find metal >/dev/null 2>&1; then
      echo "$dir"
      return 0
    fi
  done
  return 1
}

compile_metallib() {
  local output="$1"
  local dev_dir
  if ! dev_dir="$(find_metal_developer_dir)"; then
    echo "stage_xcode_resources: no Metal compiler. Install it with:" >&2
    echo "  xcodebuild -downloadComponent MetalToolchain" >&2
    echo "or commit Shaders/default.metallib from script/compile_shaders.sh" >&2
    exit 1
  fi

  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/macremote-shaders.XXXXXX")"
  local sources=()
  local src
  shopt -s nullglob
  for src in "$ROOT"/Shaders/*.metal; do
    sources+=("$src")
  done
  shopt -u nullglob
  if [[ ${#sources[@]} -eq 0 ]]; then
    echo "stage_xcode_resources: no Shaders/*.metal sources under $ROOT" >&2
    rm -rf "$tmp"
    exit 1
  fi

  local air_files=()
  local air
  for src in "${sources[@]}"; do
    air="$tmp/$(basename "${src%.metal}").air"
    DEVELOPER_DIR="$dev_dir" xcrun -sdk macosx metal -std=metal3.0 -c "$src" -o "$air"
    air_files+=("$air")
  done
  mkdir -p "$(dirname "$output")"
  DEVELOPER_DIR="$dev_dir" xcrun -sdk macosx metallib "${air_files[@]}" -o "$output"
  rm -rf "$tmp"
}

stage_module_bundle() {
  local resources="$1"
  local bundle="$resources/MacRemote_MacRemote.bundle"
  local module_resources="$bundle/Contents/Resources"

  rm -rf "$bundle"
  mkdir -p "$module_resources"
  write_module_plist "$bundle/Contents/Info.plist"

  stage_metallib "$module_resources/default.metallib"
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
