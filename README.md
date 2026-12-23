<h1 align="center">wiup</h1>
<p align="center"><strong>Mac의 Wi-Fi를 살피고, 허용한 범위에서 연결을 복구하고,<br>직접 해야 할 일이 생기면 해결 방법을 알려주는 메뉴 막대 앱</strong></p>
<p align="center">macOS 14+ · Swift · SwiftUI &amp; AppKit · 한국어 UI</p>
<p align="center"><a href="#주요-기능">주요 기능</a> · <a href="#설치">설치</a> · <a href="#상황별-시작하기">상황별 시작하기</a> · <a href="#자동-조치-조건">자동 조치 조건</a> · <a href="#개인정보와-통신">개인정보</a> · <a href="GUIDE.md">전체 사용 안내</a></p>

<p align="center"><img width="760" alt="wiup 모니터에서 최근 15분의 무선 신호와 공유기 및 인터넷 응답을 확인하는 예시" src="docs/panel-3.png"></p>

A macOS menu bar agent that checks Wi-Fi, tries recovery under rules you choose, and adjusts retries based on what happened. The interface is in Korean.

## 주요 기능

| 기능 | 설명 |
| --- | --- |
| **구간별 관측** | 무선 신호, 공유기 응답, 인터넷 응답을 약 30초마다 따로 측정해 어느 구간이 느린지 보여줍니다. |
| **자동 복구와 전환** | 허용한 경우에만 같은 Wi-Fi에 다시 연결하거나, 지정한 다른 Wi-Fi로 전환합니다. |
| **결과 확인** | 자동 조치 직후와 5분 뒤를 비교하고, 개선이 이어지지 않으면 다음 시도를 늦춥니다. |
| **행동 안내** | 직접 조치가 필요할 때 메뉴에 해결 방법과 버튼을 표시합니다. 알림은 켰을 때만 보냅니다. |
| **Wi-Fi 보안** | 암호화 방식, 등록한 접속 지점과의 일치 여부, 공공 Wi-Fi 로그인 징후를 확인합니다. |
| **주간 리포트** | 최근 7일 동안 지연과 무응답이 반복된 시간대를 찾습니다. |

<table>
  <tr>
    <td align="center" width="50%"><a href="docs/panel-5.png"><img src="docs/panel-5.png" width="400" alt="우선 Wi-Fi와 보조 Wi-Fi를 정하고 모의 실행을 선택한 자동 관리 화면"></a><br><strong>자동 관리</strong></td>
    <td align="center" width="50%"><a href="docs/recovery.png"><img src="docs/recovery.png" width="400" alt="자동 재연결 직후에는 개선됐지만 5분 확인 중 공유기 응답이 다시 불안정해진 결과 화면"></a><br><strong>관리 결과</strong></td>
  </tr>
  <tr>
    <td align="center" width="50%"><a href="docs/panel-7.png"><img src="docs/panel-7.png" width="400" alt="최근 7일의 시간대별 인터넷 응답을 칸으로 표시한 주간 리포트"></a><br><strong>주간 리포트</strong></td>
    <td align="center" width="50%"><a href="docs/places.png"><img src="docs/places.png" width="400" alt="작업실, 핫스팟, 도서관, 카페의 응답률과 응답 시간을 정리한 내 Wi-Fi 목록"></a><br><strong>내 Wi-Fi</strong></td>
  </tr>
</table>

<p align="center"><sub>모든 화면은 예시 데이터로 만들었습니다. 이미지를 누르면 크게 볼 수 있습니다.</sub></p>

## 설치

macOS 14 이상과 Swift 6 도구 모음(Xcode 16 이상에 포함)이 필요합니다. 공증된 설치 파일은 제공하지 않으므로 소스에서 빌드하세요.

```sh
git clone https://github.com/zohijin-k/wiup.git
cd wiup
bash scripts/build.sh
open dist/wiup.app
```

1. 메뉴 막대에서 점이 떠 있는 U 아이콘을 누르고 **자세히 보기**를 선택하면 모니터가 열립니다. Dock에는 아이콘이 나타나지 않습니다.
2. Wi-Fi 이름과 접속 지점을 읽으려면 macOS 위치 접근을 허용하세요. 위치 좌표는 수집하지 않습니다.
3. 처음에는 관측만 합니다. 자동 복구와 전환은 직접 켜야 작동합니다.

**업데이트**하려면 앱을 종료하고 `git pull` 후 다시 빌드하세요. **삭제**하려면 로그인 시 실행을 끄고 앱을 종료한 다음, 앱과 `~/Library/Application Support/WAVI` 폴더를 지우세요. WAVI는 wiup의 이전 이름입니다.

## 상황별 시작하기

| 상황 | 시작할 곳 |
| --- | --- |
| 집에 Wi-Fi가 하나예요 | **자동 관리 → 같은 Wi-Fi 자동 복구**를 켜세요. [자세히](GUIDE.md#wi-fi가-하나일-때) |
| 자주 쓰는 Wi-Fi가 두 개예요 | **자동 관리 → 모의 실행**에서 우선·보조 Wi-Fi를 정하고, 기록을 확인한 뒤 자동 전환을 켜세요. [자세히](GUIDE.md#연결-우선순위) |
| 끊기면 핫스팟을 쓰고 싶어요 | **모니터 → 연결 도구 → 내 Wi-Fi**에 두 곳을 등록하고 비상 연결을 지정하세요. [자세히](GUIDE.md#핫스팟이나-다른-wi-fi로-비상-연결하기) |
| 밖에서 연결한 망이 걱정돼요 | **더 보기 → Wi-Fi 보안**을 확인하세요. [자세히](GUIDE.md#27--외부-wi-fi-보안) |
| 복구가 도움이 됐는지 궁금해요 | **모니터 → 관리 결과**에서 직후와 5분 뒤를 비교하세요. [자세히](GUIDE.md#26--변화-감지와-자동-관리-결과) |

### 메뉴 막대 아이콘

<img width="384" alt="왼쪽부터 빨간 점, 노란 점, 초록 점, 회색 원 상태의 메뉴 막대 아이콘을 밝은 배경과 어두운 배경에 표시한 예시" src="docs/menu-icons.png">

| 점 | 의미 |
| --- | --- |
| 🔴 빨강 | 직접 조치가 필요합니다. 아이콘을 눌러 해결 방법을 확인하세요. |
| 🟡 노랑 | Wi-Fi를 전환하고 결과를 확인하는 중입니다. |
| 🟢 초록 | 지금 할 일이 없습니다. |
| ⚪ 회색 | 관측을 멈췄거나 최근 측정값이 부족합니다. |

## 자동 조치 조건

네 가지 조치는 모두 기본적으로 꺼져 있습니다.

| 조치 | 시도하는 때 |
| --- | --- |
| **같은 Wi-Fi 재연결** | 신호는 충분한데 공유기와 인터넷이 모두 3회 연속 응답하지 않을 때 |
| **우선 Wi-Fi로 전환** | 보조 Wi-Fi 연결을 3회 연속 확인했고, 우선 Wi-Fi의 신호가 충분하며, 오디오 사용이나 데이터 전송이 없을 때 |
| **품질에 따라 전환** | 신호가 약하고 공유기 응답이 느린 상태가 3회 이어지고, 대상의 최근 기록과 신호가 더 좋을 때 |
| **비상 연결** | Wi-Fi는 연결돼 있지만 인터넷이 3회 연속 응답하지 않을 때 |

- 실제 전환과 재연결은 합쳐서 **1시간에 한 번까지** 시도합니다. 저장된 WPA2·WPA3 개인용 Wi-Fi만 대상입니다.
- 조치 직전에 연결 상태를 다시 확인합니다. 전환한 뒤 인터넷 응답을 확인하지 못하면 원래 Wi-Fi로 복귀를 시도합니다.
- 최근 7일의 유효한 두 결과에서 모두 개선이 이어지지 않으면 재연결은 최대 24시간 동안 5회 연속 무응답을 확인하고, 품질 전환은 최대 72시간 보류합니다. **3.0에서 추가된 동작입니다.**

> [!IMPORTANT]
> 전환과 재연결은 통화나 파일 전송을 잠시 끊을 수 있습니다. 비상 연결로 핫스팟을 쓰면 모바일 데이터 요금이 발생할 수 있습니다.

정확한 기준값은 [전환과 복구](GUIDE.md#전환과-복구)와 [재시도 조정](GUIDE.md#30--복구-결과에-따른-재시도-조정)에 있습니다.

## 개인정보와 통신

측정 기록과 설정은 이 Mac에만 저장합니다. 분석 서비스를 쓰지 않으며 Wi-Fi 암호, 위치 좌표, 방문 기록은 저장하지 않습니다. 대신 연결을 확인하기 위해 다음 통신을 합니다.

| 대상 | 시점 | 내용 |
| --- | --- | --- |
| 공유기, `1.1.1.1` | 약 30초마다 | ping |
| `8.8.8.8`, `1.1.1.1:443` | 외부 응답이 없을 때 | 보조 ping, TCP 연결 확인 |
| `example.com` | 연결 품질을 측정할 때 | DNS 조회 |
| `captive.apple.com` | 로그인이 필요한 망인지 확인할 때 | HTTP 요청. **내 Wi-Fi**에서 끌 수 있습니다. |
| 집 공유기 | 집 공유기를 연결했을 때만 | UPnP 상태 조회 |
| macOS `networkQuality` | **속도 측정**을 누를 때만 | 약 12초간 업로드와 다운로드 |

보안 기준과 취약점 신고 방법은 [SECURITY.md](SECURITY.md)를 참고하세요.

## 자주 묻는 질문

**인터넷이 더 빨라지나요?**<br>
회선의 최대 속도를 높이거나 공유기를 재부팅하지 않습니다. 느린 구간을 찾고, 허용한 범위에서 연결을 다시 맺거나 바꿉니다.

**Wi-Fi 이름이 보이지 않아요.**<br>
macOS는 위치 권한이 있는 앱에만 Wi-Fi 이름을 알려줍니다. **자동 관리 → Wi-Fi 이름 표시**에서 허용하세요.

**다시 빌드했더니 권한을 또 물어봐요.**<br>
기본 빌드는 임시 서명을 사용해 빌드가 바뀌면 권한을 다시 물을 수 있습니다. 본인 인증서로 [서명을 유지하는 방법](GUIDE.md#시작하기)이 있습니다.

**메뉴 막대에 아이콘이 없어요.**<br>
공간이 부족하면 macOS가 아이콘을 숨길 수 있습니다. Spotlight에서 wiup을 다시 열면 모니터가 나타납니다.

**Wi-Fi 보안 화면에 이상이 없으면 안전한가요?**<br>
그렇게 단정할 수는 없습니다. 운영자의 신원, DNS 변조, 통신 가로채기는 [확인할 수 없는 항목](GUIDE.md#28--wi-fi-보안-판단-근거)입니다.

## 개발

```sh
swift test                 # 가상의 네트워크로 실행하며 실제 Wi-Fi를 바꾸지 않습니다
swift run wiup --check     # Wi-Fi 이름 없이 실제 상태를 한 번 측정합니다
```

판단 규칙은 [Sources/WiupCore](Sources/WiupCore), 화면과 macOS 연동은 [Sources/wiup](Sources/wiup)에 있습니다. 코드 구성과 검증 방법은 [CONTRIBUTING.md](CONTRIBUTING.md), 버전별 변경 사항은 [릴리스](https://github.com/zohijin-k/wiup/releases)를 확인하세요.

## 라이선스

[MIT](LICENSE)
