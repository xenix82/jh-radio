# JH 라디오

국내 라디오를 듣는 개인용 앱. Android와 Windows에서 같은 코드(Flutter)로 동작한다.

| Windows | Android | Android 재생 화면 |
|---|---|---|
| <img src="docs/screenshots/windows.png" width="260"> | <img src="docs/screenshots/android_1.jpg" width="260"> | <img src="docs/screenshots/android_2.jpg" width="260"> |

## 기능

- **12개 채널 라이브 재생**: KBS(1라디오, 해피FM, 클래식FM, 쿨FM), MBC(FM4U, 표준FM), SBS(파워FM, 러브FM), CBS(표준FM, 음악FM), TBS FM, BBS
- **편성표**: 전 채널 오늘 하루 편성표, 방송 중인 프로그램 강조(ON AIR, 진행률, 남은 시간)
- **지금/다음 프로그램**: 목록에 현재 프로그램, DJ, 방송 시간, 다음 프로그램 표시. 프로그램 공식 이미지 사용
- **즐겨찾기와 순서**: 별표로 즐겨찾기, 핸들을 끌어서 채널 순서 변경, 즐겨찾기만 보기
- **앞/뒤 넘기기**: 즐겨찾기 채널 사이를 이동 (앱, 알림창, 잠금 화면, 블루투스 이어폰)
- **백그라운드 재생 (Android)**: 화면을 꺼도 계속 재생, 알림창과 잠금 화면에 프로그램명, 다음 프로그램, 이미지 표시
- **노래 찾기 (Android)**: 버튼 한 번으로 Shazam(없으면 구글 노래 검색) 실행

## 실행

```sh
flutter run -d windows        # Windows
flutter run -d <기기 ID>       # Android 폰
flutter test                  # 테스트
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
