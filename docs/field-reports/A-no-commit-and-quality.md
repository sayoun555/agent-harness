# 보고 A — 커밋 없는 운용과 품질 기준 (10건)

목차: [README](README.md)

## A1

**문제.** 기능당 구현·검증 서브에이전트 구조가 루프 안에만 있었다. 루프는 커밋을 3곳에서 만들어서, 커밋을 빼려고 루프를 끄면 메인이 구현과 자기 검증을 혼자 했다

**반영.** `loop.autoCommit: false`(커밋 없는 운용). 기록은 원장과 기준선에, 보관은 패치로. 스킬 2B "루프 없이도 기능마다 다른 서브에이전트"

## A2

**문제.** init 이 추적 대상 파일(.gitignore · .claude/settings.json · docs/design)을 건드렸다

**반영.** `init --local`: 무시 목록은 .git/info/exclude, 플러그인은 settings.local.json, 설계 문서는 .harness/design

## A3

**문제.** 독립 검증의 반려가 원장에 들어가지 않아 매번 손으로 reject 했다

**반영.** verified(게이트) → reviewed(독립 검증) → passing(기록) 상태 분리, `feature review`

## A4

**문제.** 커밋 0개 저장소에서 diff · test-guard 가 비었다

**반영.** 기준선(`baseline save`, git 트리 객체). 모든 비교를 "기준 트리 대 현재 트리" 로 통일, untracked 포함

## A5

**문제.** generic 프리셋에 코드 기준이 없어 구조 문제(플래그 상태 기계, 섞인 동시성, 600줄 파일)가 전부 통과했다

**반영.** 공통 코드 기준 Q1~Q7 을 프리셋과 상관없이 항상. Android 프리셋과 A1~A6

## A6

**문제.** 크기 초과가 경고로만 끝났다

**반영.** `rules.sizePolicy: block-growth`(새로 커진 파일만 차단), 검증 컨텍스트에 게이트 경고

## A7

**문제.** stub 패턴이 Kotlin `TODO()` 같은 언어별 stub 을 놓쳤다

**반영.** 언어별 stub 패턴(Kotlin · Python · Rust · Java)

## A8

**문제.** 같은 트리 병렬에서 빌드가 충돌해 손으로 조율했다

**반영.** 같은 트리 병렬: 기능별 범위(`feature claim`) + 빌드 잠금(`lock run`)

## A9

**문제.** 전역 디스패처와 플러그인 훅이 두 번 돌았다

**반영.** 저장소 밖(사용자 전역 설정)의 디스패처를 고쳐 `.harness/project.json` 과 settings.local.json 도 본다

## A10

**문제.** 사람 결정이 설계 문서 표에만 있어 프롬프트마다 손으로 복사했다

**반영.** `design import` 가 "사람 결정" 행을 기능의 decisions 로 옮긴다
