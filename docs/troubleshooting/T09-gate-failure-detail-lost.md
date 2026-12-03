# T9. 게이트 실패 기록에 실패한 테스트 이름이 없었다

묶음: 게이트 실패의 원인을 남기기 (현장 보고 X2, 2026-12-03) · 목차: [README](README.md)

**배경.**
루프가 도는 동안 사람이 승인 대기 기능을 `feature approve` 했다. 승인은 보관한 변경을 트리에 다시 적용하고 게이트를 한 번 더 돈다(보고 H9). 첫 승인은 서버 전체 테스트 단계에서 실패했고, 2분 뒤 다시 하자 통과했다. 현장은 "루프의 빌드와 겹친 것 같다, 원인은 확인하지 못했다" 고 보고했다.
게이트는 단계마다 명령을 돌리고 출력의 끝 `loop.failureTailLines`(40)줄을 실패 요약으로 남긴다(`run_step`). 요약은 사람이 보는 출력 · 다시 구현할 지시문(`lastFailureDetail`)에 들어가고, trace 에는 앞 300자가 들어간다.

**현상.** trace 에 남은 승인 실패(기능 이름은 가렸다):
```
{"event":"approve","result":"gate-failed","step":"테스트(server)","detail":"2026-12-03T07:20:19.071+09:00  INFO rid= 47312 --- [...] [ionShutdownHook] j.LocalContainerEntityManagerFactoryBean : Closing JPA EntityManagerFactory for persistence unit 'default'\n... com.zaxxer.hikari.HikariDataSource     "}
```
사람이 본 것은 `approve ... | tail -3` 의 `BUILD FAILED in 1m 52s` 였다.

**조사 과정.**
1. 가설: 루프의 검증자가 같은 서버 폴더에서 Gradle 을 동시에 돌렸다. 검증자 기록에서 시각을 맞췄다.
   ```
   22:16:06  검증자: cd server && ./gradlew test --console=plain -q   (백그라운드, 잠금 없이)
   22:17:22  검증자의 Gradle 끝남 (exit 0)
   22:18:03  사람: feature approve 시작
   22:20:19  approve gate-failed 테스트(server)
   ```
   겹치지 않았다. 가설은 기록과 맞지 않는다. 승인 게이트가 도는 동안 검증자는 웹 e2e(Playwright, 목업 API)를 돌리고 있었다 — 기계 부하가 원인일 수는 있지만 확인하지 못했다.
2. 그럼 무엇이 깨졌나. trace 의 detail 은 종료 로그, 테스트 결과 XML 은 두 번째(통과한) 실행이 덮었다. 현장 trace 전체에서 서버 테스트 게이트 실패를 셌다.
   ```
   3 테스트(server)   — detail 이 모두 "[ionShutdownHook] ... Closing JPA EntityManagerFactory"
   ```
   승인만이 아니다. 기능 검증 실패도 같은 모양이라 다시 구현하는 구현자도 무엇이 깨졌는지 받지 못했다.
3. 가설: Gradle 이 실패한 테스트 이름을 출력하지 않는다. spring 프리셋의 테스트 명령은 `./gradlew test --console=plain -q` 다. 일부러 하나 실패하는 JUnit 테스트로 쟀다.
   ```
   $ ./gradlew test --console=plain -q        (exit 1)

   2 tests completed, 1 failed

   FAILURE: Build failed with an exception.
   * What went wrong:
   Execution failed for task ':test'.
   > There were failing tests. See the report at: file:///.../build/reports/tests/test/index.html
   ...
   BUILD FAILED in 1s

   $ ./gradlew test --console=plain           (exit 1)
   ...
   > Task :test FAILED

   ProbeTest > breaksOnPurpose() FAILED
       org.opentest4j.AssertionFailedError at ProbeTest.java:6

   2 tests completed, 1 failed
   ...
   ```
   조용히 모드에서는 실패한 테스트 이름이 출력 어디에도 없다.

**원인.**
- spring · android 프리셋의 전체 테스트 명령이 `-q` 라 Gradle 이 실패한 테스트 이름을 내지 않는다. 이름은 `build/test-results` XML 에만 있고 다음 실행이 덮는다.
- 게이트가 출력의 끝 40줄만 남기고 나머지를 지운다(`run_step` 이 임시 파일을 바로 지움). Spring 테스트는 끝에 컨텍스트 종료 로그가 쌓여 끝 40줄이 종료 로그로 찬다. trace 는 그 앞 300자다.
- 그동안 드러나지 않은 이유: 시험 프로젝트의 테스트 명령은 짧은 셸 한 줄이라 끝 40줄에 원인이 늘 들어 있었다. 현장에서는 실패한 뒤 사람이나 구현자가 테스트를 다시 돌려 찾아 왔다 — 비용이 드러나지 않았다.

**해결.**
1. 전체 출력을 남긴다(`lib/cli.sh`).
   ```bash
   # 전
   bash -c "$command" > "$log" 2>&1 || code=$?
   STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$log")"
   rm -f "$log"
   # 후 — 실패하면 STEP_LOG 에 둔다. keep_step_log 가 .harness/runs/gate/<이름>.log 로 옮긴다
   bash -c "$command" > "$STEP_LOG" 2>&1 || code=$?
   STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$STEP_LOG")"
   [[ "$code" -eq 0 ]] && drop_step_log
   ```
   `fail_gate` 가 기능 이름으로 옮기고, 요약 끝 줄에 `(전체 출력: .harness/runs/gate/<id>.log)` 를 붙인다. 요약을 쓰는 곳(사람 출력 · JSON 결과 · 다시 구현할 지시문 · 승인 실패 메시지)이 모두 경로를 받는다. trace 에는 `log` 필드로. audit 의 회귀(`<id>.log`)와 전체 테스트 실패(`audit-<워크스페이스>.log`)도 같다.
   왜 끝 줄인가: 사람이 출력을 `tail` 로 줄여 보았다(현장은 `tail -3`). 왜 기능마다 마지막 하나만: 원인을 찾을 때 필요한 것은 마지막 실패이고, Spring 로그는 크다.
2. Gradle 프리셋의 전체 테스트 명령에서 `-q` 를 뺐다. 컴파일 명령의 `-q` 는 둔다 — 컴파일 오류는 조용히 모드에서도 나온다. 이유를 프리셋의 `_testCommandAbout` 에 적었다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 출력에서 실패 줄(`FAILED` · `Error`)을 골라 요약 앞에 둔다 | 스택마다 모양이 달라 범용 패턴이 없다. Spring 의 `ERROR` 로그 줄이 잡음으로 섞인다. 전체 출력이 남으면 구현자 · 사람이 직접 찾는다 |
| trace 에 앞 300자 대신 끝 300자를 남긴다 | 끝은 `* Try: ... BUILD FAILED in 1m 52s` 라 역시 원인이 없다 |
| 테스트 결과 XML(`build/test-results`)을 복사해 둔다 | 위치가 빌드 도구마다 다르다. 출력에 이름이 나오면 필요 없다 |
| 검증자 프롬프트에 빌드 잠금 줄을 넣는다 | 이번 실패의 원인이 아니었다(시각이 겹치지 않음). 기록이 가리키지 않는 수정은 하지 않는다 — 다시 나면 남은 전체 출력으로 판단한다 |
| 승인을 루프가 도는 동안 막는다 | 승인은 사람이 루프를 기다리지 않고 하는 일이다. 원인이 겹침이라는 근거도 없다 |

**확인.**
- `test_gate_keeps_full_output_of_failed_step`: 실패한 테스트 이름이 끝 40줄 밖에 있는 acceptance → 요약에는 없고, 끝 줄이 경로, 전체 출력 파일에는 있다. trace `log`, `lastFailureDetail` 의 경로, audit 회귀의 경로, 남긴 파일이 작업 트리 변경으로 보이지 않는 것까지.
- `test_approve_runs_gates_before_committing`: 승인 게이트 실패의 trace 에 `log`.
- `test_gradle_presets_print_failing_test_names`: spring · android 테스트 명령에 `-q` 가 없다.
- 위 Gradle 실측(조용히 모드 · 보통 모드).

**배운 점.** 실패를 "기록했다" 는 것과 "원인을 알 수 있게 기록했다" 는 다르다. 요약을 자를 때는 그 도구의 실패 출력이 어디에 나오는지(앞 · 끝 · 파일)를 한 번은 실제 실패로 확인한다. 그리고 요약 밖의 원문은 지우지 말고 경로로 남긴다.
