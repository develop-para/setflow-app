# Google Play 내부 테스트

셋플로우 Android 테스트의 기본 배포 채널은 Google Play 내부 테스트입니다. 테스터는 초대 링크로 참여한 뒤 Play 스토어에서 앱을 설치하고 업데이트합니다.

##

## 서명된 App Bundle 받기

1. 앱 코드가 `main`에 올라가면 GitHub Actions의 [Build Android App Bundle](../.github/workflows/android-play-bundle.yml)이 실행됩니다. 직접 빌드하려면 Actions에서 같은 워크플로를 열고 `main`을 선택해 **Run workflow**를 누릅니다.
2. 성공한 실행의 **Artifacts**에서 `setflow-play-<version>-<build>`를 내려받아 압축을 풀면 `app-release.aab`가 나옵니다. 산출물은 14일간 보관합니다.
3. Play 빌드는 Firebase 앱 내 업데이트 SDK 없이 만듭니다. 버전 이름은 `pubspec.yaml`의 `x.y.z`를 쓰고 빌드 번호는 `git rev-list --count HEAD`로 계산합니다. [버전 체계](versioning.md)

## Play Console에 업로드하기

1. Play Console에서 셋플로우(`com.teampara.setflow`)의 **Play 앱 서명 → 업로드 키 인증서**를 열어 SHA-256을 확인합니다. 아래 명령으로 AAB 인증서의 SHA-256을 읽어 두 값이 일치하는지 확인합니다. Actions 실행 요약에도 해당 지문이 표시됩니다. [Play 앱 서명 도움말](https://support.google.com/googleplay/android-developer/answer/9842756?hl=ko)

   ```powershell
   keytool -printcert -jarfile app-release.aab
   ```

2. **최신 버전 및 번들**에서 이미 업로드한 빌드 번호를 확인합니다. 아티팩트의 빌드 번호가 기존에 사용한 번호보다 크면 업로드를 진행합니다.
3. **테스트 및 출시 → 테스트 → 내부 테스트**에서 새 버전을 만들고 `app-release.aab`와 출시 노트를 추가합니다. 내용을 검토한 뒤 내부 테스트 트랙에만 출시합니다. [버전 준비 및 출시 도움말](https://support.google.com/googleplay/android-developer/answer/9859348?hl=ko)
4. **테스터** 탭에서 내부 테스터 목록을 확인하고 참여 링크를 복사합니다. 테스터는 목록에 등록한 Google 계정으로 참여합니다. [내부 테스트 도움말](https://support.google.com/googleplay/android-developer/answer/9845334?hl=ko)

기존 Firebase APK를 다시 배포해야 할 때는 [Firebase App Distribution 절차](android-distribution.md)를 따릅니다.
