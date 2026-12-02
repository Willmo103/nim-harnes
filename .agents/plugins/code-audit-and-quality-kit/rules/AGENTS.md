# Code Audit & Quality Kit Rules

When auditing codebases, fixing defects, or authoring agent customizations:

1. **Zero Error Masking**: Never swallow exceptions (`except Exception: pass`) or comment out failing assertions.
2. **Root-Cause Documentation**: Log every bug fix with its root cause, regression test, and release note fragment via `document-code-issue-and-fix`.
3. **Progressive Disclosure**: Keep every `SKILL.md` under 350 lines (`< 200` target) and offload deep docs, examples, templates, and scripts into Tier 3 subdirectories.
