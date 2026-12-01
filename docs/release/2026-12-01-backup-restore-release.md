# 산보 v0.9.7 Android 배포

버전은 `0.9.7+21`, 패키지는 `com.sanbo.sanbo`, targetSdk 36이다.
대용량 백업을 읽고 해석할 때 중복 복사를 줄였다. GPS 좌표와 1분 기록을 나눠 저장하되 전체 복구를 하나의 트랜잭션으로 처리한다.

Android 14 에뮬레이터에서 46.93 MiB 백업으로 v0.9.6과 수정본을 두 차례 비교했다. 최대 상주 메모리가 각각 48.3%, 55.8% 줄었고 복구한 다섯 테이블의 내용이 일치했다. [측정 방법과 전체 결과](../superpowers/verification/2026-12-01-large-backup-restore.md)

기존 인증서로 서명한 APK 세 개(`app-arm64-v8a-release.apk` 포함), `app-release.aab`와 SHA-256 목록을 GitHub Releases에 제공한다.

물리 Android 기기 검증: 미실행. S26 검증은 추후 진행한다.
