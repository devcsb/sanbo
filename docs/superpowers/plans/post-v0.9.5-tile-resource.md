# 지도 응답 자원 보호 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. 사용자 지침에 따라 이 세션에서 직접 구현한다.

**Goal:** 비정상 지도 응답의 메모리 사용과 잔류 통신을 제한한다.

**Architecture:** 기존 CartoTileClient에 실제 바이트 제한과 요청별 취소를 넣고 이미지 디코딩 전에 PNG 크기를 확인한다. 지도 전용 클라이언트의 종료 시점을 화면 종료로 앞당긴다.

**Tech Stack:** Dart, Flutter, 잠긴 http 1.6.0.

**Spec:** `docs/superpowers/specs/post-v0.9.5-tile-resource-design.md`

## 제약

4 MiB 실제 본문, 전체 15초, PNG 각 변 1024픽셀 이하. 설치 의존성 버전과 lockfile을 유지하며 http의 최소 제약만 ^1.6.0으로 명확히 한다. 기록 수정, 측정 기준 변경, 키 변경과 배포를 하지 않는다.

## 작업

- [x] 기존 `test/shared/carto_basemap_test.dart`를 유지하고 `test/shared/carto_resource_test.dart`에 크기와 취소 회귀 테스트를 넣어 기존 코드에서 실패를 확인한다.
- [x] `lib/shared/widgets/carto_basemap.dart`에 요청별 중단과 제한 읽기, PNG 헤더 확인을 구현한다. 정상 병렬 요청과 키 없는 오류를 유지한다.
- [x] `lib/shared/widgets/carto_tile_provider.dart`의 즉시 종료를 구현하고 `test/widget/route_map_test.dart`에서 화면 종료와 재진입을 검증한다.
- [x] loopback 서버로 실제 HTTP 본문 중단을 검증하고 정적 분석과 전체 회귀 검사를 실행한다.
- [x] `docs/security/post-v0.9.5-review.md`에 배포 기준, 재현, 결과와 남은 범위를 기록한다.

## 검토 초점

메타데이터 누락과 거짓 값, 취소 직후 늦은 헤더, 동기 청크 오류, 다른 정상 요청의 생존, 인증 안내와 캐시 재시도 동작을 함께 확인한다.
