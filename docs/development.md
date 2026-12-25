# wiup 개발 문서

개발 환경을 준비하고, 코드를 고치고, 검증해서 릴리스하기까지의 방법을 정리했습니다. 버전별로 무엇을 왜 바꿨는지도 뒤에 있습니다. wiup에 처음 기여하는 개발자를 위한 문서입니다.

판단 기준은 [사용 안내](../GUIDE.md#전환과-복구), 기여 원칙은 [CONTRIBUTING.md](../CONTRIBUTING.md)를 참고하세요.

## 1. 시작하기

macOS 14 이상과 Swift 6 도구 모음(Xcode 16 이상)이 필요합니다. 외부 패키지는 쓰지 않습니다.

```sh
git clone https://github.com/zohijin-k/wiup.git
cd wiup
swift test
bash scripts/build.sh
open dist/wiup.app
```

### 자주 쓰는 명령

| 명령 | 하는 일 | 실제 Wi-Fi 변경 |
| --- | --- | --- |
| `swift test` | 판단 규칙 테스트 | 없음 |
| `swift run wiup --check` | 신호와 응답을 한 번 측정 (Wi-Fi 이름은 출력하지 않음) | 없음 |
| `swift run wiup --check-quality` | ping 5회와 DNS 조회 | 없음 |
| `swift run wiup --check-router` | 집 공유기의 상태 조회 가능 여부 확인 | 없음 |
| `swift run wiup --preview --quick` | 메뉴 8개 상황을 검증하고 PNG로 저장 | 없음 |
| `swift run wiup --preview` | 모든 화면을 예시 데이터로 저장 | 없음 |
| `bash scripts/build.sh` | 릴리스 빌드 후 `dist/wiup.app` 생성 | 없음 |
| `bash scripts/build.sh --check-signature` | 설치하지 않고 빌드와 서명만 확인 | 없음 |
| `bash scripts/build.sh --update` | 실행 중인 앱을 새 빌드로 교체 | 없음 |

> [!NOTE]
> `--preview`는 **현재 폴더**에 이미지를 만듭니다. 저장소가 지저분해지지 않도록 임시 폴더에서 빌드된 실행 파일을 직접 실행하세요.
>
> ```sh
> swift build
> repo=$PWD
> (cd "$(mktemp -d)" && pwd && "$repo/.build/debug/wiup" --preview --quick)
> ```

## 2. 어디를 고칠까

| 바꾸려는 것 | 먼저 볼 파일 | 함께 확인할 테스트 |
| --- | --- | --- |
| 점 색, 상태 문구 | [Monitor.swift](../Sources/WiupCore/Monitor.swift), [Indicator.swift](../Sources/WiupCore/Indicator.swift), [Advice.swift](../Sources/WiupCore/Advice.swift), [QuickStatus.swift](../Sources/WiupCore/QuickStatus.swift) | `SilentRouterTests`, `AdviceTests`, `QuickStatusTests`, `DisplayTests` |
| 우선 전환, 복귀 | [Policy.swift](../Sources/WiupCore/Policy.swift), [ActivityHold.swift](../Sources/WiupCore/ActivityHold.swift) | `PolicyTests`, `ActivityHoldTests` |
| 품질 전환, 5분 확인 | [ConnectionChoice.swift](../Sources/WiupCore/ConnectionChoice.swift), [Impact.swift](../Sources/WiupCore/Impact.swift), [RetryHistory.swift](../Sources/WiupCore/RetryHistory.swift) | `OptimizationTests`, `WatchAndReviewTests`, `RetryHistoryTests` |
| 재연결 | [Reconnect.swift](../Sources/WiupCore/Reconnect.swift) | `SingleNetworkTests` |
| 등록한 Wi-Fi, 비상 연결, 로그인 감지 | [Places.swift](../Sources/WiupCore/Places.swift), [Portal.swift](../Sources/WiupCore/Portal.swift) | `TravelTests` |
| 보안 판정 | [WiFiSecurity.swift](../Sources/WiupCore/WiFiSecurity.swift), [SecurityReport.swift](../Sources/WiupCore/SecurityReport.swift) | `SecurityTests`, `SecurityReportTests` |
| 알림과 해결 안내 | [Assistance.swift](../Sources/WiupCore/Assistance.swift), [Alerts.swift](../Sources/wiup/Alerts.swift) | `AssistanceTests` |
| 측정, 실제 연결 변경 | [Network.swift](../Sources/wiup/Network.swift) | 단위 테스트 없음. [직접 확인](#직접-확인)이 필요합니다. |

## 3. 고칠 때 지킬 것

### 판단 규칙

- 규칙은 `WiupCore`에 두고, 시각과 측정값을 인자로 받게 하세요. CoreWLAN이나 화면 코드를 가져오지 않습니다.
- **화면용 판단을 조치 조건에 쓰지 마세요.** 예를 들어 `routerSilent`는 화면과 설명에만 사용합니다. 조치 조건에 연결하면 관리형 망을 장애로 잘못 볼 수 있습니다.
- 한 번의 측정으로 상태를 확정하거나 해제하지 마세요. 이동 중에는 우연한 응답이나 누락이 흔합니다.
- 값을 읽지 못한 경우를 정상이나 유휴로 처리하지 마세요. 조치 조건에서는 보류가 기본입니다.

### 실제 연결을 바꾸는 코드

- 연결을 바꾸기 직전에 출발 망, 접속 지점, 보안, 사용 상태를 다시 확인하세요. 주변 검색에 몇 초가 걸려 그사이 상황이 바뀔 수 있습니다.
- 시도 시각을 저장한 뒤에만 연결을 바꾸세요.
- 외부 명령에는 인자를 배열로 전달하고, 셸 문자열을 만들지 마세요. 암호를 인자로 넘기지 마세요.
- `reserve` 단계는 작업 큐에서 `DispatchQueue.main.sync`를 호출합니다. 메인 스레드에서 작업 큐를 동기로 기다리면 교착 상태가 됩니다.

### 저장 형식

`Journal`은 `history.json`과 그대로 대응합니다. 해석에 실패하면 기록과 설정이 모두 초기화되므로 다음을 지키세요.

- **새 필드는 반드시 Optional로 추가하세요.** 기본값만 지정하면 기존 파일을 읽지 못합니다.
- 기존 필드의 이름과 형식, 저장되는 열거형의 `rawValue`를 바꾸지 마세요. `Mode`와 `Health`처럼 한국어 문구가 저장값인 형식도 있습니다.
- 앱 식별자 `io.github.zohijin-k.WAVI`와 `WAVI` 폴더 이름을 유지하세요. 바꾸면 권한과 기록이 이어지지 않습니다.

### 개인정보

테스트, 문서, 이슈에 실제 Wi-Fi 이름, 접속 지점 주소, `history.json`을 넣지 마세요. 테스트에는 `Campus`, `Home` 같은 가상 이름과 `02:`로 시작하는 주소를 쓰세요.

## 4. 검증

### 자동 테스트

테스트는 19개 파일, 170개입니다(`91f17e5` 기준). 일부만 실행하려면 `swift test --filter SilentRouterTests`처럼 이름을 지정하세요.

조치 조건을 바꿨다면 모르는 망, 중단된 시도, 저장 실패, 복귀 실패, 사용자의 수동 변경을 함께 테스트하세요. 고친 버그는 실제로 일어난 순서를 가상 데이터로 옮겨 테스트로 남기세요. `oneAnswerWhileMovingKeepsTheNextPlaceNormal`이 그 예입니다.

코드 형식은 `swift format lint --strict <파일>`로 확인합니다. CI에서는 검사하지 않습니다.

### 직접 확인

| 바꾼 부분 | 확인 방법 |
| --- | --- |
| 화면, 문구 | `--preview --quick`과 `--preview`로 만든 이미지 확인 |
| 측정 | `--check`를 실행하고, 앱을 켜서 표본이 3회 이상 쌓이는지 확인 |
| 자동 조치 | 끊겨도 되는 개인 망에서 모의 실행으로 먼저 확인한 뒤 실제 전환. 전체 절차는 [CONTRIBUTING.md](../CONTRIBUTING.md#manual-verification) |

### 실제 기록으로 재현하기

현장에서만 나타나는 문제는 저장된 표본을 판단 규칙에 다시 넣어 확인할 수 있습니다. `Sample`과 규칙이 모두 `WiupCore`에 있어 앱을 실행하지 않아도 됩니다.

1. 저장소 밖의 임시 폴더에 `main.swift`를 만듭니다.
2. `history.json`에서 `samples`만 읽고, 시간순으로 `Monitor`와 `Indicator.resolve`에 전달합니다.
3. `swiftc -swift-version 6 main.swift <저장소>/Sources/WiupCore/*.swift`로 빌드해 실행합니다.
4. 수정 전후의 결과를 비교합니다.

기록 파일은 읽기만 하고 저장소로 복사하지 마세요. 표본에는 Wi-Fi 이름이 없으므로 어느 망이었는지는 따로 확인해야 합니다.

## 5. 빌드와 업데이트

`scripts/build.sh`는 임시 폴더에서 앱을 만들고 서명한 뒤, 서명 검증을 통과한 경우에만 `dist/wiup.app`에 둡니다.

- **기본 빌드:** 임시 서명을 사용합니다. 다시 빌드하면 macOS가 권한을 또 물을 수 있습니다.
- **고정 서명:** 저장소 루트의 `.wiup-signing-identity`에 코드 서명 인증서의 SHA-1 지문 40자리를 한 줄로 저장합니다. 이 파일은 Git에서 제외됩니다. 지정한 인증서로 서명하지 못하면 중단하며, 임시 서명으로 대신하지 않습니다.

`--update`는 고정 서명을 쓰는 Mac에서 실행 중인 앱을 교체합니다.

1. 기존 앱이 같은 인증서로 서명됐는지, 빌드 번호가 낮아지지 않는지 확인합니다.
2. wiup 창이 열려 있으면 중단합니다. 창을 닫고 다시 실행하세요.
3. 앱을 종료하고 이전 앱을 `.build/wiup-previous.*`에 보관합니다.
4. 새 앱을 켭니다. 실행 요청이 실패하면 이전 앱으로 되돌립니다.

Finder에서는 [update.command](../scripts/update.command)를 실행하세요. 테스트를 먼저 돌린 뒤 같은 과정을 진행합니다.

## 6. CI

[test.yml](../.github/workflows/test.yml)은 브랜치 푸시와 PR마다 `macos-15-intel`에서 `swift test`와 `scripts/build.sh`를 실행합니다. 제한 시간은 15분입니다. Markdown과 `docs/`만 바꾼 경우와 태그 푸시에는 실행하지 않습니다.

Apple 칩을 쓰는 `macos-15`는 러너를 배정받지 못해 실패하는 일이 잦아 2026-12-25에 Intel 러너로 바꿨습니다. CI는 Intel에서만 확인하므로, 릴리스 전에는 Apple 칩 Mac에서도 `swift test`와 빌드를 실행하세요.

## 7. 릴리스

1. [Info.plist](../scripts/Info.plist)의 `CFBundleShortVersionString`을 올리고 `CFBundleVersion`을 1 늘립니다.
2. [GUIDE.md](../GUIDE.md) 마지막 줄의 버전을 바꿉니다.
3. `swift test`와 `bash scripts/build.sh --check-signature`를 실행합니다.
4. `Bump version to X.Y.Z`로 커밋하고 `main`에 푸시한 뒤 CI 통과를 확인합니다.
5. 해당 커밋에 `vX.Y.Z` 태그를 만들어 푸시하고 GitHub 릴리스를 작성합니다. 바뀐 점, 알려진 한계, 소스 설치 방법을 적습니다.

공증한 실행 파일은 제공하지 않으므로 릴리스에는 소스만 포함합니다.

## 8. 문제 해결

| 증상 | 확인할 것 |
| --- | --- |
| 점이 계속 회색 | 일시정지 여부, Wi-Fi가 기본 경로인지, 3회 이상 측정했는지 확인하세요. 집 Wi-Fi라면 로컬 네트워크 권한도 확인하세요. |
| 점이 초록인데 신호가 약함 | 정상 동작입니다. 초록은 할 일이 없다는 뜻이며 신호는 문구와 그래프로 표시합니다. |
| Wi-Fi 이름이 비어 있음 | 위치 권한을 확인하세요. macOS는 권한이 없는 앱과 명령줄 도구에 이름을 숨깁니다. |
| 자동 조치가 실행되지 않음 | 최근 1시간 안의 시도, 보류 기록, 보안 방식, 접속 지점 일치 여부를 확인하세요. 기업용 Wi-Fi는 대상이 아닙니다. |
| `--update`가 중단됨 | wiup 창이 열려 있는지, 다른 위치의 wiup이 실행 중인지 확인하세요. |
| CI가 단계 실행 없이 실패 | macOS 러너를 배정받지 못한 경우일 수 있습니다. 실행된 단계가 하나도 없다면 다시 실행하세요. |

## 9. 변경 이력과 결정

공개 저장소는 3.0.0부터 시작합니다. 이전 버전의 기능은 [사용 안내](../GUIDE.md)에 버전별로 남아 있습니다.

### 3.0.0 · 복구 결과에 따른 재시도 조정 (2026-12-23)

- **변경:** 최근 7일의 유효한 결과 두 건이 모두 개선 부족이면 재연결 확인을 3회에서 5회로 늘리고, 품질 전환을 최대 72시간 보류합니다.
- **이유:** 효과가 없는 조치를 되풀이하면 끊김만 늘어납니다.
- **결정:** 중단된 확인, 수동 전환, 비상 연결은 판단에서 뺐습니다. 기록이 허용 범위를 넓히거나 1시간 제한을 줄이는 일은 없습니다.

### 3.1.0 · 사용 중 전환 보류 (2026-12-23)

- **변경:** 우선 전환 전에 오디오와 전송량을 확인하고, 보류한 이유를 집계합니다.
- **이유:** 우선 전환은 현재 연결이 정상일 때도 실행되므로 통화나 전송을 끊을 수 있었습니다.
- **결정:** 전송 기준은 1초에 64 KiB입니다. 개발에 쓴 Mac에서 1초씩 40회 측정했을 때 32 KiB는 13회, 64 KiB는 3회 해당해, 32 KiB로는 평소 통신에도 자주 보류됐습니다.
- **함께 바뀐 것:** README를 기능과 설치 중심으로 다시 구성했고, 문서만 바꾼 커밋은 CI를 건너뜁니다.

### 3.1.1 · 응답하지 않는 공유기 (2026-12-24)

- **문제:** 관리형 망에서 인터넷이 정상인데도 점이 회색이고, 권한을 확인하라는 안내가 나왔습니다. 당시 기록에서 공유기는 21회 모두 응답하지 않았습니다. 이전에 쓰던 망에서는 2,195회 중 2,194회 응답했습니다.
- **변경:** 공유기만 3회 연속 응답하지 않고 인터넷 응답이 있으면 정상으로 표시합니다(`934dc48`). 재연결할 때마다 1분을 다시 기다리지 않도록 Wi-Fi 이름을 메모리에 기억합니다(`e493bd0`).
- **결정:** 전환과 재연결 조건은 바꾸지 않았습니다. 공유기 응답 없이는 느린 구간을 구분할 수 없어 `Slowdown`도 그대로 두었습니다. Wi-Fi 이름은 디스크에 남기지 않습니다.

### 3.1.2 · 이동 중 한 번 온 응답 (2026-12-25)

- **문제:** 건물을 옮기는 동안 공유기가 한 번 응답하자(281 ms) 기억이 지워졌습니다. 도착해서 화면을 연 뒤 약 40초 동안 점이 회색이었습니다.
- **변경:** 공유기가 3회 연속 응답할 때만 기억을 지웁니다(`91f17e5`).
- **검증:** 같은 이동 기록을 다시 넣었을 때 도착 후 측정이 모두 초록으로 바뀌었습니다. 이동 중 인터넷이 실제로 끊긴 구간은 회색으로 남았습니다. 테스트 2개를 추가했고 전체 170개가 통과했습니다.
- **실제 이동:** 새 빌드로 자리를 옮겼을 때 연결된 뒤 첫 측정부터 정상으로 판정됐습니다. 이때는 이동 중 공유기 응답이 없었습니다.
- **남은 확인:** 이후 이동에서 공유기가 한 번 응답하는 현상이 다시 나타났지만, 같은 망에서 다음 측정을 하기 전에 자리를 떠났습니다. 응답 직후에도 초록이 유지되는지는 테스트와 기록 재현으로만 확인했습니다.

## 10. 다음에 할 일

- 2~4주 동안의 보류 기록을 보고 오디오와 전송 기준을 다시 검토합니다. 판단 기준은 [알려진 한계와 다음 개선](../GUIDE.md#알려진-한계와-다음-개선)에 있습니다.
- 기록 파일을 해석하지 못했을 때 덮어쓰기 전에 원본을 보관하는 방법을 검토합니다. 지금은 빈 기록으로 시작합니다.
- GUIDE의 Development 항목은 `--preview --quick`이 여섯 가지 화면을 만든다고 설명하지만 실제로는 여덟 가지입니다. 다음 문서 수정 때 고칩니다.
