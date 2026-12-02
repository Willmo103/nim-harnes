---
name: generate-uat-testing-artifact
description: Generates standardized, VCS-trackable UAT test reports and logs in uat/ for commit tracking across Python, Rust, Node, or Go repositories.
---

# Generate UAT Testing Artifact Skill

Use this skill to compile automated test logs, component verification checks, and UAT sign-offs into Git-tracked testing artifacts under `uat/reports/` and `uat/logs/`.

## Workflow

1. Run the generator script from the repository root:
   ```bash
   uv run python .agents/skills/generate-uat-testing-artifact/scripts/generate_uat_report.py \
     --task <task_name> \
     --tester "Agent & User" \
     --components "API Routes, UI Views, CLI"
   ```
2. The script automatically:
   - Detects the repository name, current Git branch, and short commit SHA.
   - Auto-detects and runs the project's test runner (`uv run pytest`, `pytest`, `cargo test`, `npm test`, or custom `--test-cmd`) and saves the full output to `uat/logs/test_log_<task_name>_<timestamp>.log`.
   - Renders a formatted Markdown UAT report at `uat/reports/uat_report_<task_name>_<timestamp>.md`.
3. Stage the generated UAT artifacts when required by the repository's release workflow:
   ```bash
   git add uat/
   ```

---

## Decision Tree: UAT Artifact & VCS Report Workflow

| UAT Stage | Recommended Action | Output Target |
| :--- | :--- | :--- |
| Scaffold a new VCS-tracked `uat/` test report directory | Run `scripts/init_uat_report.py --help` and execute for target repo | `uat/<date>-<feature-slug>/README.md` |
| Generate interactive stakeholder browser test matrix | Populate `templates/uat_matrix_template.html` | `.artifacts/<session-slug>/uat_matrix.html` |
| Record final verification evidence and screenshots | Link relative `screenshots/` assets inside `uat/<slug>/README.md` | `uat/<date>-<feature-slug>/` |

> **Black-Box Script Execution**: Run `py .agents/skills/generate-uat-testing-artifact/scripts/init_uat_report.py --help` first as a black box rather than reading its full source code into context.
