# UAT & Interactive Feedback Kit Rules

When modifying UI components, frontend templates, or collecting structured multi-question user input:

1. **Interactive HTML Feedback Forms**: Render standalone HTML forms to `.artifacts/scratch/<task_name>_uat_form.html` styled with Solarized Light (`#fdf6e3` / `#eee8d5`) and Retro Dark (`#002b36` / `#073642`).
2. **Structured JSON Parsing**: Parse exported user feedback (`.artifacts/scratch/<task_name>_uat_data.json`) using `parse_uat_issues.py` before closing UAT tasks.
3. **VCS Artifact Boundary**: Keep formal UAT reports and test logs in `uat/reports/` and `uat/logs/`, and keep transient scratch files strictly inside `.artifacts/scratch/`.
