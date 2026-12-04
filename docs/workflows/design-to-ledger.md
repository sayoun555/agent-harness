# 설계 → 원장

[목차](README.md) · 쓰는 법: [설계 안내](../guide/design.md)

## 한 줄 요약

대화 세션에서 Claude 가 설계 묶음(README + 기능마다 상세 설계 파일)을 쓰고, 하네스 검사와 독립 설계 검토를 통과하고 사람이 결정할 것을 정하면, `design import` 가 기능 목록을 원장에 넣는다. 루프는 원장만 본다.

## 그림

```mermaid
flowchart TD
  A["1 design new 이름"] --> B["2 README 채우기: 요구 · 완성 정의 · 기능 분해"]
  B --> C["3 design new 이름 --features: 기능 파일 만들기"]
  C --> D["4 기능 파일 채우기(V-모델)"]
  D --> E["5 design check"]
  E -- 문제 --> D
  E --> F["6 독립 설계 검토 · 사람 결정"]
  F --> G["7 design import → 원장"]
```

## 단계

1. **`design new 이름`** → 설계 묶음 폴더와 README 양식을 만든다. `commands/design.sh:cmd_new`
2. **README 채우기** → 요구 원천(1차 문서) · 완성 정의 · UX · 공통 결정 · 기능 분해(id · 설명 · acceptance · 화면 · 앞 기능 · 보안) · 요구 추적.
3. **`design new 이름 --features`** → 기능 분해의 기능마다 `<id>.md` 를 양식으로 만든다. 설명 · 화면 · 보안 · 요구 ID 를 미리 넣는다. `new_feature_files`
4. **기능 파일 채우기** → 요구와 인수 기준, 인터페이스, 데이터, 연산 명세와 케이스 표(3개 이상), 처리 흐름, 오류 처리, 화면 상태, 설계 결정과 이유, 검증 계획, 구현 순서.
5. **`design check`** → 빈 절 · 안내 주석 · 요구 추적 · 케이스 수 · 공통 결정 일치 · 화면 링크와 사본 · 앞 기능 순서를 검사한다. `commands/design.sh:cmd_check`, `lib/design.sh`
6. **독립 설계 검토 · 사람 결정** → 다른 에이전트가 `design review-context` 로 검토한다. 되돌리기 어려운 결정(스키마 · 외부 계약 · 인증)은 사람에게 묻는다.
7. **`design import`** → 검사를 다시 통과하면 기능마다 `feature add` 를 부른다(상세 설계 · 사람 결정 · 화면 · 앞 기능 · 워크스페이스 · 보안). 이미 있는 기능은 건너뛴다. `commands/design.sh:cmd_import`

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 빈 절 · 남은 안내 주석 | `design check` | 채운다(해당 없으면 "없음 — 이유") |
| 기능 분해가 비었는데 `--features` | 명령이 멈춤 | 기능을 먼저 적는다 |
| 사람 결정 필요가 남음 | `design check` 의 unresolved | import 하지 않는다 |
| Claude Design 링크인데 사본 없음 | `design check` | 사본을 `screens/<id>/` 에 저장한다 |
| 원장에 이미 있는 기능 | import | 건너뛴다(덮어쓰지 않는다) |

## 실제 예시

```
$ harness design new memo
docs/design/memo/README.md

$ harness design check docs/design/memo
⛔ 문서 문제
   - 절이 비어 있다: ## 완성 정의
   - 절이 비어 있다: ## UX·레퍼런스
   …
   - 요구 원천이 비어 있다 — 1차 요구 문서를 적는다

$ harness design new memo --features
harness: README 의 기능 분해가 비어 있다 — 기능을 먼저 적는다
```

## 왜 이렇게 흐르나

- **기능마다 파일.** 한 파일 설계는 60~190KB 였고, 구현자가 매번 전부 읽고 다른 기능의 절을 따랐다([T5](../troubleshooting/T05-design-in-one-file.md)).
- **검사를 통과한 설계만 원장에.** 파생 문서만 보고 설계해 요구가 빠진 적이 있다(현장 보고 B13).
- **사람 결정은 import 전에.** 되돌리기 어려운 결정을 에이전트가 정하지 않는다(설계 기준 C2).
- **루프는 원장만.** 설계 문서는 사람 · 검토용이고, 루프의 진실은 원장 하나다.
