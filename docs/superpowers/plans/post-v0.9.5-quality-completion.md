# 전체 테스트 완료 검증 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. 사용자 지침에 따라 직접 구현한다.

**Goal:** Flutter 명령이 중단 후 0을 반환해도 전체 테스트 성공으로 판정하지 않는다.

**Architecture:** 기존 사람용 출력은 유지하면서 Flutter의 JSON file-reporter를 추가한다. 별도 stdlib Python 검증기가 마지막 `done.success == true`, 시작한 테스트의 완료와 실패 없음, 숨기지 않은 비건너뛰기 테스트가 하나 이상 실행됐는지 확인한다. 임시 보고서는 기존 EXIT 정리에서 삭제한다.

**Tech Stack:** Bash, Python stdlib, 현재 Flutter test의 file-reporter.

**Spec:** 이 문서의 설계와 `docs/security/2026-10-28-critical-review.md`의 중단된 검사 오판 증거.

## 제약

기존 버전과 서명 검사를 유지한다. 테스트 완료 수는 고정하지 않으며 출력 문구나 로케일에 의존하지 않는다. 명령 실패도 계속 실패한다. 프로토콜 근거는 잠긴 test_core의 `lib/src/runner/reporter/json.dart`다. 해당 소스는 중단 시 success가 null이라고 명시한다.

## 작업

- [x] `test/scripts/test_flutter_test_report.py`에 빈 보고서, 불완전 보고서, null/false 완료, 실패와 정상/skip 사례를 작성하고 실패를 관측한다.
- [x] `scripts/verify_flutter_test_report.py`를 구현하고 CLI 실패 코드도 검사한다.
- [x] `scripts/run_quality_loop.sh`에 임시 JSON 보고서와 검증 단계를 넣는다.
- [x] 실제 전체 게이트와 JSON 완료 검증 결과를 보안 검토 기록에 남긴다.
