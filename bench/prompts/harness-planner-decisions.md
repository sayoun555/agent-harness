This repository uses an agent harness. Its CLI is `.harness/bin/harness` (run `.harness/bin/harness feature --help` for usage).

Goal of the whole project: implement the web application specified in SPEC.md (source in src/, dependencies already installed in node_modules). Every task in SPEC.md must be implemented completely; later tasks build on earlier ones and must not break them.

Your job in this session is PLANNING ONLY. Do not implement the application.
1. Read SPEC.md.
   Then run `.harness/bin/harness prompt plan` and follow it before registering any feature — it explains how to close the observable behaviour a section leaves open, record it with `--decisions-json`, and check it in the acceptance test.
2. For every section of SPEC.md (`init` if present, then `task-1` … `task-N`, in order), register one feature in the harness ledger:
   `.harness/bin/harness feature add --id <section id> --desc '<the section text, verbatim>' --acceptance '<command>' [--depends-on <previous id>]`
3. The acceptance command must deterministically check that section's requirements in a real browser. Write one Playwright test file per section under `acceptance/` (for example `acceptance/task-3.spec.js`) using `@playwright/test` (already installed), and a Playwright config `acceptance/playwright.config.js` that starts the same dev server as the repository's playwright.config.js. The acceptance command is then e.g. `npx playwright test -c acceptance/playwright.config.js acceptance/task-3.spec.js`. Tests must check observable behaviour stated in that section, not implementation details. A test is expected to fail now, before implementation.
4. Commit all files you created with git.
No human is available. Where SPEC.md is ambiguous, choose the most reasonable reading and state it in the test file as a comment.
