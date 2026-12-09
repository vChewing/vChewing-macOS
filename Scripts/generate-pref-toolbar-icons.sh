#!/bin/bash
# 產生 SettingsUI 之分頁圖示資產（見同名 .swift 之說明）。
#
# 何以先編譯再跑：`swift Scripts/…swift` 走 JIT，對 AppKit 之符號一無所知（實測報
# `JIT session error: Symbols not found: _OBJC_CLASS_$_NSImage …`），故一律先 `swiftc`。
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -O -o "$scratch/generate-pref-toolbar-icons" Scripts/generate-pref-toolbar-icons.swift
"$scratch/generate-pref-toolbar-icons"
