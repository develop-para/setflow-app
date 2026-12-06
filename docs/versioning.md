# 버전 체계

Google Play 내부 테스트용 AAB와 기존 Firebase 테스트용 APK는 같은 방식으로 빌드 번호를 계산합니다. 배포 절차는 [Play 내부 테스트 안내](android-play-testing.md)에서 확인할 수 있습니다.

## 두 개의 숫자

Android 앱에는 성격이 다른 버전 값이 두 개 있습니다. 이 둘을 섞으면 "업로드는
됐는데 테스터 폰에 설치가 안 된다"는 증상이 나옵니다.

| | Flutter | Android | 역할 | 누가 정하나 |
|---|---|---|---|---|
| `1.0.0` | build-name | `versionName` | **사람이 읽는 버전.** 화면·스토어에 표시 | 손으로 올림 |
| `30` | build-number | `versionCode` | **기계가 비교하는 정수.** 업데이트 가능 판정 | 자동 계산 |

Android는 `versionCode`가 **현재 설치된 것보다 큰** APK만 덮어쓰기를 허용합니다.
같거나 낮으면 설치가 조용히 거부됩니다. 그래서 이 값은 사람이 관리하면 안 됩니다.

## versionCode = main 커밋 수

```
git rev-list --count HEAD
```

빌드 번호는 `pubspec.yaml`에 적힌 값이 아니라 **커밋 수**입니다.
로컬 스크립트와 GitHub Actions가 똑같은 이 공식을 씁니다.

**왜 이렇게 했나.** 이전에는 `pubspec.yaml`의 `+N`을 배포할 때마다 올렸습니다.
CI가 붙는 순간 이 방식은 깨집니다 — 로컬에서 올린 번호와 CI가 올린 번호가 서로를
모른 채 엇갈리고, 낮은 번호가 나중에 배포되면 테스터는 그 빌드를 받지 못합니다.
커밋 수는 어디서 계산하든 같은 값이 나오고 단조 증가하므로 이 문제가 없습니다.
덤으로 versionCode만 보고 `git log`에서 정확한 커밋을 찾아갈 수 있습니다.

커밋을 추가해야 빌드 번호가 올라갑니다. Firebase 배포 도구는 `dist/*` 태그를 기준으로 배포한 번호를 확인합니다. Play에 올리기 전에는 Play Console에서 이미 올린 번들의 번호보다 큰지 확인합니다.

## versionName = pubspec의 x.y.z — 시맨틱 버저닝, 배포마다 올린다

`pubspec.yaml`의 `version: 1.1.0+1`에서 **앞부분만** 씁니다. `+1`은
`flutter run`용 placeholder일 뿐이고 배포 빌드는 항상 덮어씁니다.

**규칙 (SemVer):**

| 자리 | 언제 올리나 | 예 |
|---|---|---|
| MAJOR | 대규모 개편, 데이터/호환성이 갈리는 변화 | 전면 리디자인, 마이그레이션 필수 |
| MINOR | **기능이 포함된 배포 묶음** (`feat` 커밋이 하나라도 있으면) | 함께 운동 추가 |
| PATCH | 버그 수정만 있는 배포 묶음 | 버튼 색 수정 |

**Firebase에 배포할 때는 이전 배포와 versionName이 달라야 합니다.** 로컬 배포 스크립트와 Firebase 워크플로는 마지막 `dist/*` 태그 시점의 pubspec과 버전을 비교합니다. Play AAB의 versionName도 빌드할 때 pubspec에서 읽습니다.

스토어 정식 출시는 그 시점의 현재 버전으로 나갑니다 — 출시를 위해 번호를
되돌리거나 맞추지 않습니다.

## dist/* 태그 = Firebase 배포 이력

Firebase 배포가 성공하면 `dist/<versionCode>` 태그가 찍히고 origin에 푸시됩니다.
이 태그가 두 가지 역할을 합니다:

1. **릴리스 노트의 시작점** — 다음 배포의 노트는 `dist/30..HEAD`의 커밋 제목들로
   자동 생성됩니다 (merge 커밋 제외).
2. **중복 배포 차단** — 마지막 태그보다 크지 않은 번호는 거부됩니다.

서명 검증을 마친 APK는 같은 GitHub Actions 실행의 `setflow-<versionName>-<versionCode>` 아티팩트에도 14일간 보관합니다. Firebase의 임시 파일 주소가 만료되어도 로그인한 팀원이 이 파일을 내려받을 수 있습니다. 로컬에 보관할 때는 `artifacts/setflow-<versionName>-<versionCode>.apk`를 사용합니다.

```powershell
git tag -l 'dist/*' --sort=-version:refname   # 배포 이력 최신순
git show dist/30                              # 그 빌드가 정확히 어느 커밋인지
git log dist/29..dist/30 --oneline            # 두 배포 사이 변경
```

## Firebase 릴리스 노트

기본은 자동 생성입니다. 직접 쓰려면:

```powershell
pwsh tool/distribute-android.ps1 -Notes "휴식 타이머 위젯 수정"
```

자동 생성 결과가 곧 테스터가 읽는 글이므로, **커밋 메시지 제목이 릴리스 노트
품질을 결정합니다.** 커밋 제목을 사용자 관점에서 쓰면 그대로 쓸 만한 노트가
나옵니다.

## 노션 배포 기록

Firebase 배포가 끝나면(태그가 찍힌 뒤) `tool/notion_release_note.dart`가 노션 **셋플로우 › 셋플로우 배포 기록**
데이터베이스에 한 줄을 남깁니다 — CI와 로컬 배포 스크립트 둘 다. 열: 버전·빌드·배포일·채널·
**작업자(그 범위 커밋의 author)**·요약 작성(자동/Claude/Codex/사람)·커밋 범위·GitHub compare 링크.
본문은 커밋 제목 목록이고, 사람이 읽을 요약은 에이전트 스킬(`.claude/skills/release-notion`)이
`--update`로 덧씁니다.

- 토큰: CI는 `NOTION_TOKEN` 시크릿, 로컬은 `.env.notion-mcp`(Codex 노션 MCP와 같은 파일).
- DB id: `tool/notion-release.json`.
- 같은 빌드는 두 번 만들지 않습니다(재실행 안전). 지난 배포를 채우려면
  `dart tool/notion_release_note.dart --build N`.

## 전체 흐름

```
main에 앱 코드 푸시 또는 Build Android App Bundle 수동 실행
  → 서명 전 AAB → 승인된 Windows PC에서 서명 → Play Console에서 내부 테스트 출시

Distribute Android 수동 실행 또는 pwsh tool/distribute-android.ps1
  → 서명된 APK → Firebase 업로드 → dist/N 태그 → 노션 기록
```

로컬에서 Firebase에 배포하면 스크립트가 태그를 푸시합니다. 다음 Firebase 배포는 그 태그부터 릴리스 노트를 만듭니다.
