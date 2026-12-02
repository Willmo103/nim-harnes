---
name: dev-02-self-documentation
description: Always-on self-documentation standards keeping README.md, AGENTS.md, release notes, bug root-cause logs, and implementation plans synchronized with code changes.
trigger: always_on
---

# Rule DEV_02: Self-Documentation & Documentation Rules

Code edits without corresponding documentation updates are incomplete. Follow the single-owner partitioning defined in `RFC_03-documentation-ownership.md` alongside these workflow rules:

## 1. Release Notes (`changelog.d/` or `CHANGELOG.md`)
- Every user-visible feature, behavior change, breaking change, or bug fix must record a release note:
  - If the repository uses `changelog.d/` fragments (per `RFC_03-documentation-ownership.md`), add `changelog.d/<slug>.<category>.md`.
  - Otherwise, add an entry in `CHANGELOG.md` under the active release header (`Added`, `Changed`, `Fixed`, `Removed`, or `Security`).

## 2. Synchronization of `README.md` and `AGENTS.md`
- **`README.md` / `docs/user/`**: Update whenever CLI commands, service options, environment variables, or setup instructions change.
- **`AGENTS.md` / `docs/dev/`** (and `CLAUDE.md` / `GEMINI.md` if not symlinked): Update whenever internal architecture, module boundaries, database schemas, or development/test workflows evolve.

## 3. Documenting Bug Fixes & Code Issues
- When resolving a code defect, log the root cause, original error traceback, and resolution methodology using the `document-code-issue-and-fix` skill (`.agents/skills/document-code-issue-and-fix/SKILL.md`).

## 4. Preserving Comments & Inline Context
- Preserve existing docstrings, type annotations, and why-focused comments unless the target logic is explicitly rewritten or removed.

## 5. Mandatory Implementation Plan Presentation
- Whenever an implementation plan is created or updated in `.artifacts/<session-slug>/implementation-plan.md`, present the plan directly to the user for review before executing destructive or large-scale code changes.
