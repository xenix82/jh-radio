# 달빛 라디오

국내 라디오를 듣는 개인용 앱. Android와 Windows에서 같은 코드(Flutter)로 동작한다.

| Windows | Android | Android 재생 화면 |
|---|---|---|
| <img src="docs/screenshots/windows.png" width="260"> | <img src="docs/screenshots/android_1.jpg" width="260"> | <img src="docs/screenshots/android_2.jpg" width="260"> |

## 기능

- **12개 채널 라이브 재생**: KBS(1라디오, 해피FM, 클래식FM, 쿨FM), MBC(FM4U, 표준FM), SBS(파워FM, 러브FM), CBS(표준FM, 음악FM), TBS FM, BBS
- **편성표**: 전 채널 오늘 하루 편성표, 방송 중인 프로그램 강조(ON AIR, 진행률, 남은 시간)
- **지금/다음 프로그램**: 목록에 현재 프로그램, DJ, 방송 시간, 다음 프로그램 표시. 프로그램 공식 이미지 사용
- **즐겨찾기와 순서**: 별표로 즐겨찾기. 목록은 즐겨찾기 먼저, 길게 눌러 끌면 순서 변경
- **앞/뒤 넘기기**: 목록 순서대로 전체 채널 이동 (앱, 알림창, 잠금 화면, 블루투스 이어폰)
- **바로 지금 방송으로**: 일시정지 후 재생하면 멈춘 지점이 아니라 지금 나오는 방송으로 이동
- **백그라운드 재생 (Android)**: 화면을 꺼도 계속 재생, 알림창과 잠금 화면에 프로그램명, 다음 프로그램, 이미지 표시
- **밤 창가 도트 애니메이션**: 재생 여부에 따라 조명·노트북·고양이가 달라지고, 달은 오늘의 실제 모양
- **설정**: 슬립 타이머, 음성 안내, 이어폰 분리 시 종료 (Android), 버전 확인
- **새 버전 알림**: 실행할 때 GitHub에 새 버전이 있으면 목록 위에 안내, 누르면 바로 받기
- **노래 찾기 (Android)**: 버튼 한 번으로 Shazam(없으면 구글 노래 검색) 실행

## 설치 (Flutter 없이)

[Releases](https://github.com/xenix82/jh-radio/releases/latest)에서 받는다.

**Android**
1. `jh-radio-android-x.y.z.apk`를 폰에서 받는다.
2. 파일을 누르고 "출처를 알 수 없는 앱 설치"를 한 번 허용하면 설치된다.

**Windows**
1. `jh-radio-windows-x.y.z.zip`을 받아 원하는 폴더에 압축을 푼다.
2. `app.exe`를 실행한다. (바탕화면 바로가기를 만들어 두면 편하다)
3. "VCRUNTIME140.dll이 없습니다" 오류가 나면 [Visual C++ 재배포 가능 패키지(x64)](https://aka.ms/vs/17/release/vc_redist.x64.exe)를 설치한다.

## 개발 실행

```sh
flutter run -d windows        # Windows
flutter run -d <기기 ID>       # Android 폰
flutter test                  # 테스트

# 배포 파일 만들기
flutter build apk --release       # build/app/outputs/flutter-apk/app-release.apk
flutter build windows --release   # build/windows/x64/runner/Release/ 폴더 전체
```

## 구조

| 파일 | 역할 |
|---|---|
| `lib/main.dart` | 화면 (채널 목록, 미니/전체 플레이어, 편성표) |
| `lib/audio_handler.dart` | 재생, 알림창/잠금 화면 연동 |
| `lib/hls_relay.dart` | 라이브 스트림을 앱 안에서 이어 붙여 재생기에 전달 |
| `lib/resolver.dart` | 방송국별 스트림 주소 받기 |
| `lib/schedule.dart` | 방송국별 편성표 받기/해석 |
| `assets/channels.json` | 채널 목록 |

방송국 스트림과 편성표는 각 방송국이 공개한 웹 주소를 사용한다. 방송국이 주소나 페이지 구조를 바꾸면 해당 채널의 재생이나 편성표가 멈출 수 있다.
