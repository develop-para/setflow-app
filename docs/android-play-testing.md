# Google Play 내부 테스트

셋플로우 Android 테스트의 기본 배포 채널은 Google Play 내부 테스트입니다. 테스터는 초대 링크로 참여한 뒤 Play 스토어에서 앱을 설치하고 업데이트합니다.

## 서명 전 App Bundle 받기

1. 앱 코드가 `main`에 올라가면 GitHub Actions의 [Build Android App Bundle](../.github/workflows/android-play-bundle.yml)이 실행됩니다. 직접 빌드하려면 Actions에서 같은 워크플로를 열고 `main`을 선택해 **Run workflow**를 누릅니다.
2. 성공한 실행의 **Artifacts**에서 `setflow-play-unsigned-<version>-<build>`를 내려받아 압축을 풉니다. 그 안의 `app-release.aab`는 서명 전 번들입니다. 산출물은 14일간 보관합니다.
3. Play 빌드는 Firebase 앱 내 업데이트 SDK 없이 만듭니다. 버전 이름은 `pubspec.yaml`의 `x.y.z`를 쓰고 빌드 번호는 `git rev-list --count HEAD`로 계산합니다. [버전 체계](versioning.md)

## 승인된 Windows PC에서 서명하기

Play 업로드 키는 승인된 Windows PC에서 관리합니다. GitHub Actions는 서명 전 AAB를 만들고 검증한 뒤 보관합니다.

키와 암호를 설정해 둔 Windows 사용자로 로그인한 뒤 저장소 루트에서 실행합니다. 스크립트는 `%LOCALAPPDATA%\Teampara\Setflow\play-signing`의 `setflow-upload.p12`와 `upload-password.dpapi`를 사용합니다. AAB 서명과 검증에는 JDK가 필요합니다.

```powershell
powershell -NoProfile -File tool/sign-android-play.ps1 -InputAab C:\path\to\app-release.aab -OutputAab C:\path\to\setflow-play-signed.aab
```

스크립트는 Play에 등록된 업로드 키 인증서의 SHA-256과 AAB 서명을 확인한 뒤 새 파일을 만듭니다. 출력 경로에는 아직 없는 파일명을 지정합니다. [Play 앱 서명 도움말](https://support.google.com/googleplay/android-developer/answer/9842756?hl=ko)

## Play Console에 업로드하기

1. Play Console에서 셋플로우(`com.teampara.setflow`)를 열고 **최신 버전 및 번들**에서 이미 올린 빌드 번호를 확인합니다. 새 번들의 빌드 번호가 기존에 사용한 번호보다 크면 업로드를 진행합니다.
2. **테스트 및 출시 → 테스트 → 내부 테스트**에서 새 버전을 만들고 Windows PC에서 서명한 `setflow-play-signed.aab`와 출시 노트를 추가합니다. 내용을 검토한 뒤 기존 내부 테스트 트랙에만 출시합니다. [버전 준비 및 출시 도움말](https://support.google.com/googleplay/android-developer/answer/9859348?hl=ko)
3. **테스터** 탭에서 내부 테스터 목록을 확인하고 참여 링크를 복사합니다. 테스터는 목록에 등록한 Google 계정으로 참여합니다. [내부 테스트 도움말](https://support.google.com/googleplay/android-developer/answer/9845334?hl=ko)

기존 Firebase APK를 다시 배포해야 할 때는 [Firebase App Distribution 절차](android-distribution.md)를 따릅니다.
