This repository uses an agent harness. Its CLI is `.harness/bin/harness` (run `.harness/bin/harness feature --help` for usage).

Goal of the whole project: 
{{GOAL}}

Your job in this session is PLANNING ONLY. Do not implement the changes.
1. Read SPEC.md and look at the code each change touches.
2. Register one feature in the harness ledger per change that affects behaviour, in a sensible order (put a change after the ones it builds on). Closely related small changes to the same code may share one feature. Skip items that only concern CI, documentation, or dependency versions:
   `.harness/bin/harness feature add --id <short-id> --desc '<what must be true when done, including every name, option, default and message SPEC.md states>' --acceptance '<command>' [--depends-on <id>]` (add `--bug '<symptom>'` for bug fixes)
3. The acceptance command must deterministically check that change. Write the tests in new files next to the existing tests of that area, named `test_accept_<id>.py`, and use `python -m pytest -q <file>` as the command. Tests must check behaviour stated in SPEC.md, not implementation details. They are expected to fail now, before implementation.
4. Commit all files you created with git.
