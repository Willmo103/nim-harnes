---
name: document-code-issue-and-fix
description: Documents code bugs, root-cause analyses, regression tests, and resolution details in release notes and session artifacts across any repository.
---

# Document Code Issue and Fix Skill

Use this skill whenever a bug, defect, or unexpected runtime failure is diagnosed and resolved.

## Execution Steps

1. **Record Root Cause**:
   Document the exact trigger, error/exception traceback, file path, and line numbers responsible for the defect inside `.artifacts/<session-slug>/walkthrough.md` (or the linked GitHub issue/PR).

2. **Document Resolution**:
   Detail the structural fix applied (e.g., schema migration, boundary validation guard, concurrency fix, or query parameter binding) and why it prevents recurrence.

3. **Add Regression Test**:
   Following `RFC_04-substrate-and-test-ownership.md`, add or extend a regression test in the owning test suite (`tests/`) that reproduces the original failure and proves the fix turns green.

4. **Update Release Notes**:
   - If the repository uses `changelog.d/` fragments, create `changelog.d/<slug>.fixed.md`.
   - Otherwise, add an entry under the `### Fixed` section in `CHANGELOG.md`.

---

## Decision Tree: Selecting the Defect Logging Scope

| Defect Context | Required Documentation Targets | Verification Artifact |
| :--- | :--- | :--- |
| Bug fix in a repo with `changelog.d/` | `changelog.d/<slug>.fixed.md` + `.artifacts/<session-slug>/walkthrough.md` | Regression test command & output |
| Bug fix in a repo with `CHANGELOG.md` | `CHANGELOG.md` (`### Fixed`) + `.artifacts/<session-slug>/walkthrough.md` | Regression test command & output |
| Critical root-cause investigation | Dedicated RCA section in `.artifacts/<session-slug>/after_action_breakdown.md` | Exact traceback + before/after diff summary |
