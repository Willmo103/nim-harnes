---
name: rules-index
description: Catalog and naming standard (<DOMAIN>_<NN>-<kebab-slug>.md) for all 13 distributable governance and domain rules in dot-agents/rules/.
trigger: manual
---

# Distributable Governance & Domain Rules Catalog (`dot-agents/rules/`)

Every rule in `dot-agents/rules/` follows the standardized `<DOMAIN>_<NN>-<kebab-slug>.md` naming convention (`^[A-Z]{2,5}_[0-9]{2}-[a-z0-9]+(-[a-z0-9]+)*\.md$`) with mandatory YAML frontmatter (`name`, `description`, `trigger: always_on | model_decision | glob | manual`).

## 1. Naming Convention & Domain Prefixes

| Prefix | Domain Family | Default Trigger | Included In Profiles |
| :--- | :--- | :--- | :--- |
| **`AG_NN`** | Agent Session & Artifact Governance | `always_on` | `minimal`, `core`, `python`, `ui-uat`, `full` |
| **`RFC_NN`** | Architecture, RFCs, Documentation & Testing | `always_on` | `core`, `python`, `ui-uat`, `full` |
| **`DEV_NN`** | Core Engineering, Documentation & Git Workflow | `always_on` | `minimal`, `core`, `python`, `ui-uat`, `full` |
| **`LANG_NN`** | Language & Stack Domain Standards | `glob` | `core`, `python`, `full` |
| **`UAT_NN`** | UI Validation, HTML Feedback & VCS Testing | `model_decision` | `ui-uat`, `full` |

---

## 2. Rule Inventory (`dot-agents/rules/`)

### `AG_NN` — Agent Session & Artifact Governance
- **[`AG_01-artifact-isolation.md`](AG_01-artifact-isolation.md)** (`always_on`): Isolates transient plans (`implementation-plan.md`), feedback forms, `walkthrough.md`, and `after_action_breakdown.md` inside `.artifacts/<session-slug>/`.

### `RFC_NN` — Architecture, RFCs, Documentation & Testing Governance
- **[`RFC_01-invariants-and-deny-list.md`](RFC_01-invariants-and-deny-list.md)** (`always_on`): Standing architectural invariants (one source of truth, substrate alignment, loud integrity failures, bounded resources) and the architectural deny-list.
- **[`RFC_02-change-lanes-and-rfcs.md`](RFC_02-change-lanes-and-rfcs.md)** (`always_on`): Change lanes (`S`/`M`/`L`), `docs/rfcs/YYYY-MM-DD-kebab-title.md` naming, mandatory YAML frontmatter schema, `docs/rfcs/README.md` registry sync, and anti-amnesia lifecycle.
- **[`RFC_03-documentation-ownership.md`](RFC_03-documentation-ownership.md)** (`always_on`): The 7-Zone Content Ownership Matrix (`AGENTS.md`, `docs/user/`, `docs/dev/`, `docs/rfcs/`, `changelog.d/`, `docs/releases/`, Code & Tests) and audience firewall rules.
- **[`RFC_04-substrate-and-test-ownership.md`](RFC_04-substrate-and-test-ownership.md)** (`always_on`): Full-page upstream substrate reading protocol (`**Surveyed:**` block) and single-owner test & regression discipline (`docs/dev/testing.md`).

### `DEV_NN` — Core Engineering, Self-Documentation & Git Workflow
- **[`DEV_01-core-engineering.md`](DEV_01-core-engineering.md)** (`always_on`): Modular vertical-slice architecture, schema migrations, CLI/service launcher pattern, zero error masking, Solarized/Retro-Dark report palette, and zero magic numbers.
- **[`DEV_02-self-documentation.md`](DEV_02-self-documentation.md)** (`always_on`): Release note fragments (`changelog.d/` or `CHANGELOG.md`), `README.md`/`AGENTS.md` sync, bug root-cause logging, and mandatory implementation plan presentation.
- **[`DEV_03-git-and-pr-workflow.md`](DEV_03-git-and-pr-workflow.md)** (`always_on`): Trunk vs. tiered branching auto-detection, Conventional Commits, working tree hygiene, and draft PR verification lifecycle.

### `LANG_NN` — Language & Stack Domain Rules
- **[`LANG_01-python-coding.md`](LANG_01-python-coding.md)** (`glob: *.py, pyproject.toml`): Router/handler modularity, Pydantic boundary validation, parameterized SQL, vector/LLM resilience, and `pytest`/`ruff` gates.

### `UAT_NN` — UI Validation, Interactive HTML Feedback & VCS Testing
- **[`UAT_01-ui-validation-and-uat.md`](UAT_01-ui-validation-and-uat.md)** (`model_decision`): Pre-commit UI UAT verification gate, `uat/` VCS reports/logs, and custom HTML feedback loop.
- **[`UAT_02-ui-component-checklist.md`](UAT_02-ui-component-checklist.md)** (`model_decision`): Scope, Solarized/Retro-Dark theme contrast, zoom/viewport scaling (`70%` to `375px`), and 5-step UAT execution checklist.
- **[`UAT_03-html-feedback-forms.md`](UAT_03-html-feedback-forms.md)** (`model_decision`): Required fields and JSON export parsing (`parse_uat_issues.py`) for interactive HTML UAT feedback forms.
- **[`UAT_04-vcs-testing-artifacts.md`](UAT_04-vcs-testing-artifacts.md)** (`model_decision`): Version-controlled `uat/reports/` and `uat/logs/` sign-off artifact standards vs. git-ignored `.artifacts/` scratch.
