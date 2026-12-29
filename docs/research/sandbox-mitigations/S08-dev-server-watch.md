# S08. 개발 서버의 파일 감시 — 알림 서비스 열기(끝남), 폴링은 마지막 수단

목차: [README](README.md) · 출처: [T13](../../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md) · 방법: [S00](S00-plan.md)

## 단점

- macOS 샌드박스 안에서 재귀 파일 감시가 `EMFILE` 로 실패했다. 파일 이벤트 서비스(FSEvents) 조회가 막혀서다(T13).
- T13 에서 nextjs 프리셋이 `allowMachLookup: ["com.apple.FSEvents"]` 를 열어 풀었다.
- 남은 것(T13 의 확인하지 못한 것): Next 개발 서버 자체가 FSEvents 로 도는지는 `fs.watch` 로만 봤다.

## 조사

**Next.js 의 감시.**
- Turbopack 의 개발 감시는 기본으로 운영체제의 감시(macOS 는 FSEvents)를 쓴다.
- `next.config` 의 `watchOptions.pollIntervalMs` 를 주면 폴링으로 바뀐다(Next.js 소스 `hot-reloader-turbopack.ts`).
- Turbopack 소스는 폴링을 "slow and inefficient, it should only be used as a last resort" 라고 적는다(`turbo-tasks-fs/src/watcher/mod.rs`).
- webpack 쪽은 `WATCHPACK_POLLING` 환경 변수다. Context7 이 찾은 Next.js 소스 설명에 나온다. Next.js 공식 문서에서 직접 확인하지는 못했다.

**Linux.**
- inotify 는 bubblewrap 안에서도 같은 커널을 쓴다. Mach 같은 서비스 조회가 없다.
- 그래서 macOS 의 제약은 없다. 대신 감시 수 한도(`fs.inotify.max_user_watches`)가 문제일 수 있다. 샌드박스와는 상관없다.
- 직접 돌려 보지 않았다 — **확인하지 못함.**

## 보완안

1. **지금 그대로 둔다(FSEvents 하나만 엶).** 여는 범위가 작다. 파일 변경 알림만 받는 서비스다(T13).
2. **Next 개발 서버를 샌드박스 안에서 한 번 띄워 고친 파일이 다시 빌드되는지 본다.** T13 의 빈 곳을 메운다.
   - srt + `allowMachLookup: ["com.apple.FSEvents"]` 로 모델 없이 볼 수 있다(S00 의 방법).
   - 아직 하지 않았다.
3. **폴링은 문서에만 둔다.** FSEvents 를 열 수 없는 환경(예: 사용자가 Mach 조회를 더 좁힌 경우)의 마지막 수단으로 프리셋 설명에 한 줄 적는다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| nextjs 프리셋이 처음부터 폴링을 켠다 | 원본 소스가 마지막 수단이라고 한다. CPU 를 늘 쓰고 변경 감지가 늦다. FSEvents 하나를 여는 쪽이 작다 |
| Mach 조회를 모두 연다(`*`) | Chromium 도 못 고치고(T13) 격리만 약해진다 |
