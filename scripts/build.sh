#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/wiup.app
identity=-
if [[ -f .wiup-signing-identity ]]; then
  identity=$(cat .wiup-signing-identity)
  if ! [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "Invalid certificate fingerprint in .wiup-signing-identity" >&2
    exit 1
  fi
elif [[ -d "$app" ]] && codesign -dv "$app" 2>&1 | grep -q '^Signature size='; then
  echo "Restore .wiup-signing-identity before replacing a certificate-signed build." >&2
  exit 1
fi

swift build -c release --product wiup
mkdir -p dist .build/wiup.iconset
stage=$(mktemp -d .build/wiup-sign.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/wiup.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp .build/release/wiup "$bundle/Contents/MacOS/wiup"
cp scripts/Info.plist "$bundle/Contents/"
.build/release/wiup --iconset .build/wiup.iconset
iconutil -c icns .build/wiup.iconset -o "$bundle/Contents/Resources/wiup.icns"
codesign --force --sign "$identity" --timestamp=none --identifier io.github.zohijin-k.WAVI "$bundle"
codesign --verify --strict --verbose "$bundle"
if [[ "$identity" != - ]]; then
  codesign --verify --strict -R="identifier \"io.github.zohijin-k.WAVI\" and certificate leaf = H\"$identity\"" "$bundle"
fi
# Only install after successful signing. Never fall back to ad hoc on a signing error.
if [[ "$#" == 1 && "$1" == --check-signature ]]; then
  codesign -d -r- "$bundle"
  exit 0
fi
if [[ "$#" == 1 && "$1" == --update ]]; then
  [[ "$identity" != - && -d "$app" && ! -L "$app" ]]
  # Only replace an app signed by this exact identity.
  codesign --verify --strict -R="identifier \"io.github.zohijin-k.WAVI\" and certificate leaf = H\"$identity\"" "$app"
  version=$(plutil -extract CFBundleShortVersionString raw -o - "$bundle/Contents/Info.plist")
  previous=$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")
  next=$(plutil -extract CFBundleVersion raw -o - "$bundle/Contents/Info.plist")
  [[ "$previous" =~ ^[0-9]+$ && "$next" =~ ^[0-9]+$ && "$previous" -le "$next" ]]
  if diff -qr "$app" "$bundle" >/dev/null; then
    echo "이미 같은 빌드를 사용 중이에요."
    exit 0
  fi
  backup=$(mktemp -d .build/wiup-previous.XXXXXXXX)
  swift - <<'SWIFT'
import AppKit
let expected = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  .appendingPathComponent("dist/wiup.app").standardizedFileURL.path
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.zohijin-k.WAVI")
if apps.isEmpty { exit(0) }
guard apps.count == 1, let app = apps.first, app.bundleURL?.standardizedFileURL.path == expected else {
  print("다른 위치의 wiup이 실행 중이라 중단했어요.")
  exit(1)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String:Any]]
guard let windows, !windows.contains(where: {
  ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier &&
  ($0[kCGWindowLayer as String] as? Int) == 0
}) else {
  print("wiup에서 편집 중인 내용을 저장하고 창을 닫은 뒤 다시 실행하세요.")
  exit(1)
}
guard app.terminate() else { exit(1) }
for _ in 0..<50 {
  RunLoop.current.run(until: Date().addingTimeInterval(0.1))
  if app.isTerminated { exit(0) }
}
print("wiup이 작업 중이라 업데이트를 중단했어요.")
exit(1)
SWIFT
  if ! mv "$app" "$backup/wiup.backup"; then
    open -g "$app"
    exit 1
  fi
  if ! mv "$bundle" "$app" || ! codesign --verify --strict "$app" || ! open -g "$app"; then
    if [[ -e "$app" ]]; then mv "$app" "$backup/failed.backup"; fi
    mv "$backup/wiup.backup" "$app"
    open -g "$app"
    echo "실행 요청에 실패하여 이전 버전으로 복구했어요." >&2
    exit 1
  fi
  echo "wiup $version 업데이트 완료. 이전 앱은 $backup 안에 보관했어요."
  exit 0
fi
ditto "$bundle" "$app"
codesign --verify --strict --verbose "$app"
