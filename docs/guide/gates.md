# 게이트 — 결정론 검사

[안내 목차](README.md) · [기능 목록](../../README.md)

## 부품

`check` 는 인자가 없으면 기준(HEAD 또는 기준선) 대비 바뀐 파일을, `--staged` 면 스테이징된 파일을, `--all` 이면 untracked 를 포함한 전체를 본다.

`check` 가 도는 곳은 넷이다: 편집 훅(Edit · Write 직후), 게이트(`feature verify` 의 크기 다음 · 컴파일 전), git 훅, CI.
- 게이트는 그 기능의 범위가 있으면 그 파일만, 없으면 기준 대비 바뀐 파일을 본다. 차단 항목에서만 실패한다.
- 게이트에도 넣은 까닭: 훅은 Edit · Write 에만 걸려, 구현자가 셸로 쓴 파일(`cat > … <<EOF`)은 거치지 않았다(현장 보고 Z3, [트러블슈팅 T12](../troubleshooting/T12-check-bypassed-by-shell-writes.md)).

### `check` — 차단

강한 stub 마커·하드코딩 시크릿

막는가: 차단 — **새로 더한 줄에만.** 기준에 이미 있던 줄과 자리만 옮긴 줄은 막지 않고 수만 알린다. `--all` 의 기준은 하네스를 끼운 커밋이다(얕은 복제처럼 알 수 없으면 모두 막는다). 파일 전체를 보던 때는 이미 있던 큰 저장소에서 파일의 43% 를 고칠 수 없었다([T39](../troubleshooting/T39-check-blocks-existing-code.md)).
추상 메서드에 `raise NotImplementedError` 를 쓰는 라이브러리처럼 규칙이 맞지 않으면 `rules.stubMarkerPattern` 을 프로젝트에서 바꾼다.

### `check` — 경고

약한 마커(임시·추후·일단)·파일 크기·하드코딩 값(프리셋 패턴)

막는가: 경고

### `check` — 금지 패턴 (`rules.forbiddenImports`)

규칙마다 파일 글롭 · 패턴(ERE) · 메시지, `severity: block` 이면 차단(기본 경고). 의존성 방향(도메인이 바깥 층을 import 하지 않는다)이나 흔적 문구 금지처럼 프로젝트가 정한다.
기본은 소스 확장자(`source.extensions`)의 파일에만 건다. `everyFile: true` 를 적은 규칙은 소스가 아닌 텍스트 파일(문서 · 설정)에도 건다 — 문서만 바뀐 변경에서 흔적 문구가 지나갔다(현장 보고 AA6). 모든 규칙을 문서에 걸지 않는 것은, 코드 의존성 규칙이 그 패턴을 예로 든 문서까지 막기 때문이다. 바이너리는 보지 않는다.

```json
{"id": "no-tool-trace", "files": "*", "pattern": "Co-Authored-By", "message": "흔적 문구", "severity": "block", "everyFile": true}
```

### `test-guard`

테스트 케이스·assertion 합계 감소, skip 증가

막는가: 차단 (파일별 감소는 경고)

### 재현 — 버그 수정만 (`feature add --bug`)

완료 기준이 통과한 뒤, 고친 코드만 기준으로 되돌리고 같은 명령을 한 번 더 돌린다. 그때도 통과하면 버그를 잡지 못하는 시험이다. 끝나면 고친 코드를 되살린다(끊겨도 다음 명령이 되살린다).
실패한 출력은 원장의 `reproduction` 에 남아 검증자가 "증상 때문에 실패했나" 를 본다. 재현 시험은 고치는 코드와 다른 시험 파일에 둔다. 흐름: [bug-fix.md](../workflows/bug-fix.md)

막는가: 차단

### 전체 테스트

`build.testCommand` 는 `build.testCommandWhen` 에 따라 돈다. `audit`(기본): 루프 끝 audit 에서 한 번 — 싸지만 어느 기능이 깨뜨렸는지는 모르니 기능을 되돌리지 않고 보고서 · 루프 결과(`auditTestsFailed`)에 남긴다. `verify`: 게이트마다 acceptance 다음 — 느리지만 깨뜨린 기능에서 바로 잡힌다. `off`: ci 에서만. acceptance 는 기능마다 자기 것만 확인하니, 어느 acceptance 도 덮지 않는 기존 테스트를 지키는 장치다. `harness options on tests-per-feature [워크스페이스,…]` 로 `verify` 를 켠다 — 워크스페이스가 있으면 워크스페이스마다 적는다(워크스페이스는 루트의 `build` 를 물려받지 않아 루트에 적으면 아무 데도 닿지 않는다). Gradle 프리셋(spring · android)의 전체 테스트 명령은 `-q` 를 붙이지 않는다 — 조용히 모드의 Gradle 은 실패한 테스트 이름을 내지 않는다(현장 보고 X2, 실측)

막는가: audit: 보고 · verify: 다시 대기열

### 포맷

`build.formatCheckCommand` 가 verify 의 컴파일 다음 게이트로 돈다. 검증자는 포맷을 보지 않으니(기준에 없다) 이게 유일한 확인이다. 구현자는 끝내기 전에 `formatCommand` 로 맞춘다(같은 트리 병렬에서는 다른 기능의 파일까지 바꾸니 돌리지 않는다). `init` 이 빌드 파일에 설정된 Spotless · ktlint · Prettier 를 찾아 채우고, 없으면 경고한다. 루프 전부터 실패하면 사전 점검이 멈춘다(남의 코드로 모든 기능이 막히지 않게). 레거시 코드에는 Spotless 의 ratchet 보다 한 번 전체 포매팅해 커밋하기를 권한다 — ratchet 은 바뀐 줄이 아니라 바뀐 파일 전체를 검사해서, 한 줄 고친 기능의 diff 가 파일 전체로 커진다

막는가: 차단

### `risk`

위험 파일(결제·인증 등) 변경 시 자동 커밋 대신 사람 승인. 승인(`feature approve`)은 보관한 변경을 지금 트리에 다시 적용한 뒤 게이트를 한 번 더 돌리고, 실패하면 커밋하지 않는다

막는가: 승인 대기

### `guard`

클라우드 · 운영 DB · 배포를 바꾸는 셸 명령(terraform apply · supabase db push · oci … create · kubectl apply …)을 에이전트가 실행하려 하면 사람에게 묻는다. 사람이 없는 실행에서는 막힌다

막는가: 사람 확인

### `run`

실행 렌즈: 설치·실행·스크린샷·로그를 모아 검증자에게 (UI 전용, 꺼져 있음)

막는가: 실행 실패면 게이트 실패

### `figma`

렌더된 컴포넌트를 Figma 디자인과 측정 비교 (UI 전용, 꺼져 있음)

막는가: 미달이면 실패

### `ci`

CI 백스톱: 전체 check → compile → format → test(워크스페이스마다). 설정이 없거나 빌드 파일이 아직 없어 건너뛴 단계가 있으면 마지막 줄이 "통과" 가 아니다(`HARNESS_STRICT=1` 이면 실패)

막는가: 실패
