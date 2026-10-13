---
title: 파일 접근 권한
nav_order: 4
---

# 파일 접근 권한(샌드박스) (초안)

## 목적

macOS App Sandbox 환경에서 사용자가 고른 영상/음악 파일을 읽고, 결과물을 내보낼 위치에 쓸 수 있어야 한다. tempo(iOS, 마이크 녹음 권한만 다룸)에는 없던 고려사항이라 새로 정리한다.

## 검토 방향(초안, 아직 확정 아님)

- App Sandbox 엔타이틀먼트: 내보내기(#6)에서 사용자가 저장 창으로 고른 위치에 파일을 써야 해서 `com.apple.security.files.user-selected.read-write`(빌드 설정 `ENABLE_USER_SELECTED_FILES = readwrite`)를 쓴다. 가져온 원본의 북마크는 그대로 읽기 전용으로 만든다.
- 앱을 재실행해도 이전에 가져온 파일에 다시 접근하려면 **security-scoped bookmark** 저장이 필요하다(그냥 경로 문자열만 저장하면 재실행 후 접근 권한이 사라짐). 가져올 때 원본마다 읽기 전용 북마크를 만들어 `MediaAsset.bookmarkData`에 저장하고(#1), 원본을 열 때 `MediaFileAccess`가 북마크를 풀어 접근 권한을 얻는다. 한 번 얻은 권한은 앱이 켜져 있는 동안 유지한다.
- 내보내기 위치도 사용자가 매번 선택하게 할지, 마지막 내보낸 폴더를 기억해둘지 결정 필요.

## 결정 사항(#127 App Store 심사 준비)

- 엔타이틀먼트(배포 빌드에서 확인): App Sandbox, 사용자가 고른 파일 읽기·쓰기, 동영상 폴더 읽기·쓰기(동영상 폴더로 내보내기, #130), 마이크(내레이션). Hardened Runtime 켬. 네트워크 엔타이틀먼트는 없다(7단계 MCP 서버를 넣을 때 따로 더한다).
- 앱이 쓰는 곳: 프로젝트 저장소(SwiftData)·프록시·손떨림 분석·내레이션 녹음·예제 원본은 컨테이너의 Application Support, 빈 화면 영상은 컨테이너 임시 폴더, 설정·프리셋은 컨테이너의 `UserDefaults`. 컨테이너 밖은 북마크로 다시 연 원본, 저장 창으로 고른 내보내기 위치, ~/Movies/palladium뿐이다.
- 개인정보 매니페스트(`palladium/PrivacyInfo.xcprivacy`): 추적 없음, 수집하는 데이터 없음(네트워크를 쓰지 않음). 필수 사유 API는 `UserDefaults`(CA92.1 — 앱 자신의 설정만 읽고 씀)뿐이다. 파일 타임스탬프·디스크 용량·부팅 시각 API는 쓰지 않는다 — 새로 쓰면 매니페스트에 사유를 더한다.
- Info.plist(빌드 설정 `INFOPLIST_KEY_*`): 카테고리 `public.app-category.video`, `ITSAppUsesNonExemptEncryption = NO`(암호화 기능 없음), 정보 창 저작권 "© 2026 KalGookSoo". iOS 빌드 키는 8단계(#123)까지 그대로 둔다.
- 첫 출시 버전 `MARKETING_VERSION = 1.0.0`, 빌드 번호 1.

## 미정 사항

- 프로젝트 파일 자체를 어디에 저장할지(앱 컨테이너 내부 vs 사용자가 고른 폴더)
- 드래그&드롭으로 폴더째 가져오는 것까지 지원할지(폴더 접근은 파일 단위보다 권한 처리가 더 복잡함)
