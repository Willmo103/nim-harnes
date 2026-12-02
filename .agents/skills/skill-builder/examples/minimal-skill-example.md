# Minimal Single-File Skill Example

When a workflow is short (`< 80` lines), deterministic, and requires no helper scripts or templates, a single `SKILL.md` file is sufficient.

## Directory Structure

```text
document-code-issue-and-fix/
└── SKILL.md
```

## Example `SKILL.md`

```markdown
---
name: document-code-issue-and-fix
description: Documents code bugs, root-cause analyses, regression tests, and resolution details in release notes and session artifacts across any repository.
---

# Document Code Issue and Fix Skill

Use this skill whenever a bug, defect, or unexpected runtime failure is diagnosed and resolved.

## Execution Steps

1. **Record Root Cause**:
   Document the exact trigger, error traceback, file path, and line numbers inside `.artifacts/<session-slug>/walkthrough.md`.
2. **Document Resolution**:
   Detail the structural fix applied and why it prevents recurrence.
3. **Add Regression Test**:
   Extend the owning test module in `tests/` to reproduce the failure first and prove the fix turns green.
4. **Update Release Notes**:
   Add a fragment in `changelog.d/<slug>.fixed.md` or an entry under `### Fixed` in `CHANGELOG.md`.
```
