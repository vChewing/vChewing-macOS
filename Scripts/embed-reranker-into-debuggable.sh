#!/bin/sh
# Builds a release-optimized reranker CLI and embeds it into
# vChewingDebuggable.app, together with the SwiftExtension dylib it links.
#
# The CLI must be release-optimized: RerankerServer enforces an 80ms inference
# deadline and fails open to all-zero scores when a debug build cannot finish.

set -eu

if [ -z "${TARGET_BUILD_DIR:-}" ] || [ -z "${WRAPPER_NAME:-}" ]; then
  echo "error: embed-reranker-into-debuggable.sh must run as an Xcode build phase" >&2
  exit 1
fi

repo_root="${SRCROOT:?SRCROOT is required}"
package_path="$repo_root/Packages/vChewing_OSNeutral_LibVanguard"
app_dir="$TARGET_BUILD_DIR/$WRAPPER_NAME"
macos_dir="$app_dir/Contents/MacOS"
frameworks_dir="$app_dir/Contents/Frameworks"
archs="${ARCHS:-$(uname -m)}"
scratch_root="$repo_root/.build/reranker-debuggable"

mkdir -p "$macos_dir" "$frameworks_dir" "$repo_root/.build"
stage_dir="$(mktemp -d "$repo_root/.build/reranker-embed.XXXXXX")"
trap 'rm -rf "$stage_dir"' EXIT

for arch in $archs; do
  case "$arch" in
    arm64 | x86_64) ;;
    *)
      echo "error: unsupported architecture '$arch' for reranker embedding" >&2
      exit 1
      ;;
  esac

  scratch_path="$scratch_root-$arch"
  echo "note: [reranker] Building release helper for $arch..."
  /usr/bin/xcrun swift build \
    --package-path "$package_path" \
    --scratch-path "$scratch_path" \
    --configuration release \
    --product reranker \
    --arch "$arch"

  products_dir="$scratch_path/out/Products/Release"
  if [ ! -x "$products_dir/reranker" ] || [ ! -f "$products_dir/libVanguardSwiftExtension.dylib" ]; then
    echo "error: reranker build products missing under $products_dir" >&2
    exit 1
  fi
  cp "$products_dir/reranker" "$stage_dir/reranker.$arch"
  cp "$products_dir/libVanguardSwiftExtension.dylib" "$stage_dir/libVanguardSwiftExtension.$arch.dylib"
done

helper_path="$macos_dir/reranker"
extension_path="$frameworks_dir/libVanguardSwiftExtension.dylib"

set -- "$stage_dir"/reranker.*
if [ "$#" -gt 1 ]; then
  /usr/bin/lipo -create "$@" -output "$helper_path"
else
  cp "$1" "$helper_path"
fi
chmod 755 "$helper_path"

set -- "$stage_dir"/libVanguardSwiftExtension.*.dylib
if [ "$#" -gt 1 ]; then
  /usr/bin/lipo -create "$@" -output "$extension_path"
else
  cp "$1" "$extension_path"
fi
chmod 644 "$extension_path"

# The SwiftPM-built helper only knows @loader_path; point it at the app's
# Frameworks directory so it can load the bundled SwiftExtension dylib.
if ! /usr/bin/otool -l "$helper_path" | /usr/bin/grep -Fq '@executable_path/../Frameworks'; then
  /usr/bin/install_name_tool -add_rpath '@executable_path/../Frameworks' "$helper_path"
fi

sign_identity="${CODE_SIGN_IDENTITY:--}"
/usr/bin/codesign --force --sign "$sign_identity" --timestamp=none "$helper_path"
/usr/bin/codesign --force --sign "$sign_identity" --timestamp=none "$extension_path"

echo "note: [reranker] Embedded reranker CLI and SwiftExtension dylib into $app_dir"
