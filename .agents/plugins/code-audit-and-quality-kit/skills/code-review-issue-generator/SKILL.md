---
name: code-review-issue-generator
description: Generates an interactive, single-page HTML code audit and review report with ready-to-post GitHub issues, dynamic severity charts, filters, search, and a guarded issue-creation script.
---

# Code Review & Issue Generator Skill

Use this skill when auditing any codebase for bugs, misconfigurations, HTML defects, security vulnerabilities, or performance bottlenecks. It compiles findings into an interactive, self-contained HTML report that lets reviewers filter issues, toggle selections, add notes, copy a JSON selection payload back to the agent, or download a guarded PowerShell script to create GitHub issues via `gh`.

## Capabilities & Architecture

1. **Standalone Dark-Mode Glassmorphic Report**:
   - Dynamic conic-gradient severity donut chart (`Critical`, `High`, `Medium`, `Low`).
   - Filter chips by Severity and Category (`Security`, `Bug`, `HTML`, `Performance`, `Code Quality`, `Config`, etc.).
   - Instant client-side search across issue IDs, titles, file locations, and Markdown bodies.
   - LocalStorage persistence for checkbox states and reviewer notes.
2. **Guarded GitHub Issue Creation**:
   - Generates a standalone PowerShell script (`create_audit_issues.ps1`) with dry-run duplicate detection, explicit `YES` confirmation, `--body-file` safe quoting, and `.artifacts/gh-actions.log` audit logging.
3. **Auto-Detected Repository Metadata**:
   - Automatically detects `owner/repo` from `git config --get remote.origin.url` when `--repo` is omitted.

## Finding Data Schema

```json
{
  "id": "SEC-01",
  "sev": "High",
  "cat": "Security",
  "labels": ["bug", "security"],
  "loc": "src/app/routers/auth.py:31-69",
  "title": "Security: Rate limit bypass via X-Forwarded-For",
  "sum": "One-line executive summary of the issue.",
  "body": "## Summary\nDetailed markdown description...",
  "status": "Optional status badge (e.g. In progress)"
}
```

## Quick Start & Usage

### 1. Automated Static Sweep
Run the heuristics scanner across source files and HTML templates (automatically skips `.git`, `.venv`, `node_modules`, `.artifacts`, and `.agents`):

```bash
uv run python .agents/skills/code-review-issue-generator/scripts/sweep_codebase.py \
  --root . \
  --output .artifacts/scratch/sweep_findings.json
```

### 2. Generate Interactive HTML Report
Compile findings into a standalone HTML presentation (auto-detects `--repo` from Git remote if omitted):

```bash
uv run python .agents/skills/code-review-issue-generator/scripts/generate_audit_report.py \
  --input .artifacts/scratch/sweep_findings.json \
  --output .artifacts/scratch/code_audit_report.html
```

### 3. Programmatic Usage in Python Scripts

```python
import importlib.util
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "generate_audit_report",
    ".agents/skills/code-review-issue-generator/scripts/generate_audit_report.py",
)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

mod.generate_report(
    findings=[
        {
            "id": "BUG-01",
            "sev": "High",
            "cat": "Bug",
            "labels": ["bug"],
            "loc": "src/auth.py:42",
            "title": "Bug: Missing None check on session lookup",
            "sum": "Unhandled AttributeError when session is expired.",
            "body": "## Summary\nWhen session is None...",
        }
    ],
    output_path=Path(".artifacts/scratch/audit_report.html"),
)
```

---

## Decision Tree: Code Review & Audit Execution

| Audit Goal | Recommended Action | Output Target |
| :--- | :--- | :--- |
| Automated static metrics scan (syntax, long functions, bare excepts, TODOs) | Run `scripts/scan_codebase_metrics.py` as a black box | JSON summary (`--json`) |
| Interactive stakeholder review & severity filtering | Populate `templates/code_audit_report_template.html` | `.artifacts/<session-slug>/code_audit_report.html` |
| Convert triaged findings into actionable tickets | Group by Critical / High / Medium / Low with file+line links | `.artifacts/<session-slug>/walkthrough.md` |

> **Black-Box Script Execution**: Run `py .agents/skills/code-review-issue-generator/scripts/scan_codebase_metrics.py --help` first as a black box rather than reading its full source code into context.
