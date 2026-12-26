#!/bin/bash
# 由內而外重簽一個 .app：巢狀程式碼各自沿用既有 entitlements（通常沒有），
# 最外層 app 套用指定 entitlements（未指定則沿用既有）。
#
# 為何不叫 `codesign --deep`：`--deep` 會把最外層 app 的 entitlements 一併套到
# 巢狀程式碼上。唯音 app 有 App Sandbox；其內嵌的 reranker 是無 Info.plist 的
# 單一執行檔，套上 app-sandbox 後會於系統初始化 App Sandbox 時因取不到
# bundle identifier 而 SIGTRAP（GitHub #629）。巢狀執行檔與 dylib
# 必須先各自簽章，再簽外層 app。
#
# 用法：
#   Scripts/sign-app-inside-out.sh <app-path> <identity-or-team-id> [app-entitlements-path]
set -euo pipefail

usage() {
  cat <<'EOF'
用法：sign-app-inside-out.sh <app-path> <identity-or-team-id> [app-entitlements-path]

  app-path                 要重簽的 .app bundle 路徑
  identity-or-team-id      codesign 身分（可用裸 Team ID）
  app-entitlements-path    最外層 app 使用的 entitlements plist；省略則沿用既有

巢狀程式碼（巢狀 bundle、Mach-O、dylib、helper）一律保留其自身既有
entitlements，不會繼承最外層 app 的 entitlements。
EOF
}

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  usage
  exit 0
fi
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  usage >&2
  exit 2
fi

APP="$1"
IDENTITY="$2"
APP_ENTITLEMENTS="${3:-}"

[ -d "$APP" ] || {
  echo "錯誤：找不到 app bundle：$APP" >&2
  exit 1
}
if [ -n "$APP_ENTITLEMENTS" ] && [ ! -s "$APP_ENTITLEMENTS" ]; then
  echo "錯誤：entitlements 檔不存在或為空：$APP_ENTITLEMENTS" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d -t vchewing-sign-inside-out)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 依路徑深度由深到淺列出所有巢狀程式碼：巢狀 bundle、含 Info.plist 的資源 bundle
# 與 Mach-O。先簽內層，外層 bundle 的封印才不會被隨後的內層簽章破壞。
collect_targets() {
  local app="$1"
  {
    find "$app" -mindepth 1 -type d \
      \( -name '*.app' -o -name '*.framework' -o -name '*.xpc' -o -name '*.appex' \) -print
    find "$app" -mindepth 1 -type d -name '*.bundle' -print | while IFS= read -r bundle; do
      if [ -f "$bundle/Contents/Info.plist" ]; then printf '%s\n' "$bundle"; fi
    done
    # 不以可執行位篩選：dylib／framework 可為 0644，仍須逐一重簽。
    find "$app" -type f -print | while IFS= read -r candidate; do
      case "$(file -b "$candidate" 2>/dev/null)" in
        Mach-O*) printf '%s\n' "$candidate" ;;
      esac
    done
  } | awk '{ n=gsub(/\//, "/"); print n "\t" $0 }' | sort -t "$(printf '\t')" -k1,1nr \
    | cut -f2-
}

SIGN_COUNTER=0
sign_target_preserving_entitlements() {
  local target="$1"
  local ent
  SIGN_COUNTER=$((SIGN_COUNTER + 1))
  ent="${TMP_DIR}/entitlements.${SIGN_COUNTER}.plist"
  if codesign -d --entitlements :- "$target" >"$ent" 2>/dev/null && [ -s "$ent" ]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" \
      --entitlements "$ent" "$target"
  else
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$target"
  fi
  rm -f "$ent"
}

TARGETS_FILE="${TMP_DIR}/targets.txt"
collect_targets "$APP" >"$TARGETS_FILE"
while IFS= read -r target; do
  [ -n "$target" ] || continue
  sign_target_preserving_entitlements "$target"
done <"$TARGETS_FILE"

if [ -n "$APP_ENTITLEMENTS" ]; then
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    --entitlements "$APP_ENTITLEMENTS" "$APP"
else
  sign_target_preserving_entitlements "$APP"
fi
