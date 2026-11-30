# 산보 v0.9.6 Android 배포

후보 버전은 `0.9.6+20`, 패키지는 `com.sanbo.sanbo`, targetSdk 36이다.
지도 응답 한 개를 최대 4 MiB로 제한하고 PNG 크기를 디코딩 전에 확인한다.
화면을 닫거나 15초를 초과하면 진행 중인 지도 통신을 취소한다.

이전 공개 버전은 v0.9.5다. 기존 인증서로 서명한 ABI별 APK 세 개
(`app-arm64-v8a-release.apk` 포함), `app-release.aab`와 SHA-256 목록을
GitHub Releases로 배포한다. 파일별 해시는 릴리즈에 첨부한 `SHA256SUMS_v0.9.6.txt`에서 확인한다.

물리 Android 기기 검증: 미실행. 변경의 근거와 회귀 검사는
[보안과 성능 검토](../security/post-v0.9.5-review.md)에 기록했다.
