#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build -c release

app_dir="${HOME}/Applications/AI Usage.app"
binary="${root}/.build/release/AIUsageWidget"

mkdir -p "${HOME}/Applications"
rm -rf "$app_dir"
mkdir -p "${app_dir}/Contents/MacOS"
cp "$binary" "${app_dir}/Contents/MacOS/AIUsageWidget"
cp "${root}/Info.plist" "${app_dir}/Contents/Info.plist"
chmod +x "${app_dir}/Contents/MacOS/AIUsageWidget"
codesign --force --sign - "$app_dir"

if pgrep -f "${app_dir}/Contents/MacOS/AIUsageWidget" >/dev/null 2>&1; then
  pkill -f "${app_dir}/Contents/MacOS/AIUsageWidget" || true
  sleep 0.4
fi

open "$app_dir"
echo "Installed ${app_dir}"
