#!/bin/bash
# Run from Finder or Terminal on the Mac that built the current signed app.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -s .wiup-signing-identity || ! -d dist/wiup.app ]]; then
  echo "기존 서명 키와 dist/wiup.app이 필요해요. 처음 설치하는 경우 README를 확인하세요." >&2
  exit 1
fi
echo "wiup 테스트를 시작합니다. 열려 있는 wiup 설정은 저장하고 창을 닫아 주세요."
swift test --quiet
bash scripts/build.sh --update
