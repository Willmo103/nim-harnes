# UAT Verification Report: {{ TASK_NAME }}

- **Date**: {{ DATE }}
- **Repository**: `{{ REPO_NAME }}`
- **Branch**: `{{ BRANCH }}`
- **Tester / Evaluator**: {{ TESTER }}

## 1. Scope of Changes
- **Target Components**: {{ COMPONENTS }}
- **Git Commit Baseline**: `{{ COMMIT_HASH }}`

## 2. Automated Test Suite Execution

```text
{{ TEST_LOG_SUMMARY }}
```

## 3. Component & Theme Verification Matrix

| Component / Surface | Light Mode (`#fdf6e3`) | Dark Mode (`#002b36`) | Responsive / 70% Zoom | Status |
| :--- | :--- | :--- | :--- | :--- |
{{ COMPONENT_ROWS }}

## 4. User Acceptance Sign-off

- [x] Automated test suite cleanly passed
- [x] Build / package verification completed
- [x] Interactive HTML UAT feedback form reviewed & issues resolved
- [x] VCS testing artifact committed to Git

**Final UAT Verdict**: **APPROVED FOR COMMIT**
