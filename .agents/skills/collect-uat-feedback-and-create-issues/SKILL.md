---
name: collect-uat-feedback-and-create-issues
description: Generates custom interactive HTML feedback forms for UAT, collects structured JSON data, and parses form responses into agent-actionable issue tasks.
---

# Collect UAT Feedback & Create Issues Skill

Use this skill whenever conducting User Acceptance Testing (UAT) on UI components, web views, or new feature implementations in any repository.

## Workflow Steps

### Step 1: Render the Custom HTML Feedback Form
1. Copy `.agents/skills/collect-uat-feedback-and-create-issues/templates/uat_feedback_form.html` to `.artifacts/scratch/<task_name>_uat_form.html`.
2. Customize the default project or task title in the HTML if desired (or pass `?project=<RepoName>&task=<TaskName>` in the URL query string).
3. Direct the user to open `.artifacts/scratch/<task_name>_uat_form.html` in their web browser.

### Step 2: User Form Submission
1. The user selects the overall UAT verdict (`PASS`, `PASS_WITH_ISSUES`, `FAIL`) and adds itemized bug reports or feature requests.
2. The user clicks **"Save JSON to Workspace"** (or **"Download JSON"**), saving `.artifacts/scratch/<task_name>_uat_data.json`.

### Step 3: Parse Issues & Execute Agent Fixes
1. Run the issue parser script:
   ```bash
   uv run python .agents/skills/collect-uat-feedback-and-create-issues/scripts/parse_uat_issues.py \
     --json-path .artifacts/scratch/<task_name>_uat_data.json
   ```
2. The script parses all submitted issue items and writes `.artifacts/scratch/<task_name>_parsed_issues.md`.
3. Resolve each reported bug in code, re-run tests, and generate the final VCS UAT report via `generate-uat-testing-artifact`.

---

## Decision Tree: UAT Feedback Triage & Issue Generation

| Input Source | Recommended Action | Output Target |
| :--- | :--- | :--- |
| Exported JSON file from interactive HTML feedback form | Run `scripts/parse_uat_feedback.py --input <json> --output <md>` | Structured issue backlog Markdown |
| Inline user feedback notes in chat | Log verbatim in `.artifacts/<session-slug>/user-feedback_N.md` | Prioritized remediation plan |
| Regression / blocker failures (`FAIL` / `BLOCKED`) | Escalate to P0/P1 action items with reproduction steps | `.artifacts/<session-slug>/implementation-plan.md` |

> **Black-Box Script Execution**: Run `py .agents/skills/collect-uat-feedback-and-create-issues/scripts/parse_uat_feedback.py --help` first as a black box rather than reading its full source code into context.
