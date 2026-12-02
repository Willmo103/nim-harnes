---
name: collect-user-inputs
description: Generates custom interactive HTML forms to collect structured user decisions, design preferences, or UAT feedback as JSON in any repository.
---

# Collect User Inputs & Interactive Feedback Skill

Use this skill when you need structured, multi-field input from the user (such as architectural questionnaires, feature configuration choices, or UI UAT sign-offs) that would be tedious to answer in plain chat.

## Workflow Steps

### Step 1: Render the Interactive HTML Form
1. For standard UAT and bug collection, copy `.agents/skills/collect-uat-feedback-and-create-issues/templates/uat_feedback_form.html` to `.artifacts/scratch/<task_name>_uat_form.html`.
2. For custom design questionnaires, author a self-contained HTML file at `.artifacts/scratch/<task_name>_input_form.html` styled with Solarized Light (`#fdf6e3` / `#eee8d5`) and Retro Dark (`#002b36` / `#073642`).
3. Include a **"Save JSON to Workspace"** button (`window.showSaveFilePicker` with Blob download fallback) that exports `.artifacts/scratch/<task_name>_uat_data.json`.

### Step 2: Direct User to Complete the Form
1. Ask the user to open `.artifacts/scratch/<task_name>_uat_form.html` in their browser, fill out the fields, and save the JSON output.

### Step 3: Parse JSON & Execute Tasks
1. Run `.agents/skills/collect-uat-feedback-and-create-issues/scripts/parse_uat_issues.py --json-path .artifacts/scratch/<task_name>_uat_data.json` (or read the custom JSON directly) to convert user selections into an actionable task list.

---

## Decision Tree: Selecting the User Input Pattern

| Question Complexity | Recommended Mechanism | Target Artifact |
| :--- | :--- | :--- |
| 1-3 quick architectural choices in chat | Structured multiple-choice prompt with `(Recommended)` default | `.artifacts/<session-slug>/user-feedback_1.md` |
| Multi-section specification or UAT sign-off (4+ items) | Generate standalone Retro-Dark HTML questionnaire from `templates/questionnaire_template.html` | `.artifacts/<session-slug>/questionnaire.html` |
