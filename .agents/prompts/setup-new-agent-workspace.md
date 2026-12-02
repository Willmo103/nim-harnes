---
name: setup-new-agent-workspace
description: Initialize the standard .agents/ workspace structure, rules, .artifacts/ session isolation, and GitHub CLI helper scripts in any repository.
version: 2.0.0
---

# Agentic Workspace Setup & Governance Workflow

This workflow initializes a standardized, agent-ready development workspace in any repository. It establishes directory structures, core governance rules, `.artifacts/` session logging conventions, and safe GitHub CLI (`gh`) integration for issue tracking and pull request management.

## Phase 1: Directory Structure Initialization

Run the following cross-platform Python one-liner (or PowerShell/Bash equivalent) to create the core directories and `.gitignore` entries:

```bash
python3 -c '
from pathlib import Path
for d in [".agents/rules", ".agents/skills", ".agents/prompts", ".agents/scripts", ".agents/memory", ".artifacts/scratch"]:
    Path(d).mkdir(parents=True, exist_ok=True)
print("Initialized .agents/ and .artifacts/ directories.")
'
```

Ensure `.artifacts/` (session scratch and UAT working data) is added to `.gitignore` while keeping `.agents/` tracked in version control.

## Phase 2: Core Agent Rules (`.agents/rules/`)

Ensure the repository includes the standard rule modules in `.agents/rules/` and links them from `AGENTS.md` (`CLAUDE.md` symlink):

1. `AG_01-artifact-isolation.md` — Isolates per-session plans, prompts, feedback, walkthroughs, and after-action breakdowns under `.artifacts/<session-slug>/`.
2. `RFC_01-invariants-and-deny-list.md` — Standing engineering invariants and architectural deny-list.
3. `RFC_02-change-lanes-and-rfcs.md` — S/M/L blast-radius change lanes and RFC lifecycle.
4. `RFC_03-documentation-ownership.md` — Content ownership matrix and release-note hygiene.
5. `RFC_04-substrate-and-test-ownership.md` — Upstream full-page reading and single-owner test discipline.
6. `DEV_01-core-engineering.md`, `DEV_02-self-documentation.md`, and `DEV_03-git-and-pr-workflow.md` — Day-to-day code, documentation, and Git/PR workflow rules.

## Phase 3: Safe Automation Helper Script (`.agents/scripts/workspace_helper.py`)

Use `.agents/scripts/workspace_helper.py` to initialize `.artifacts/<session-name>/` directories and create linked GitHub issues, branches, and draft PRs without shell-injection hazards (`shell=False` argument lists):

```bash
# Initialize an isolated session artifact directory
python3 .agents/scripts/workspace_helper.py init-session "my-feature-slug" "Verbatim user prompt text"

# Create a GitHub issue, checkout a feature branch from the default branch, and open a linked draft PR
python3 .agents/scripts/workspace_helper.py setup-task "Add caching layer" "Detailed issue body"
```

## Phase 4: Verification Checklist

1. [ ] `.agents/` and `.artifacts/` folder structures are present.
2. [ ] `AGENTS.md` exists at the repository root (with `CLAUDE.md` symlinked if using Claude Code).
3. [ ] `python3 .agents/scripts/check_agents_repo.py` passes with zero errors.
4. [ ] GitHub CLI (`gh auth status`) is authenticated when using `workspace_helper.py setup-task`.
