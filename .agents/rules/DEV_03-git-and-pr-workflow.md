---
name: dev-03-git-and-pr-workflow
description: Git branching, Conventional Commit formatting, working tree hygiene, and draft PR lifecycle rules adaptable to single-trunk or tiered-branch repositories.
trigger: always_on
---

# Rule DEV_03: Git & Pull Request Governance Rules

This rule defines Git practices for managing branches, commit messages, working tree hygiene, and pull requests across any repository.

## 1. Branching Strategy (Auto-Detect Trunk vs. Tiered Branches)

Before creating a branch, inspect the repository's existing branches (`git branch -a`) and follow the active topology:

- **Standard Single-Trunk Repositories (`main` or `master`)**:
  - Branch off the latest default trunk (`git checkout -b feature/<slug> main` or `fix/<slug>`).
  - Open draft Pull Requests targeting `main` (`gh pr create --draft --base main`).
- **Tiered Release Repositories (`development` -> `production` -> `main`/`master`)**:
  - When `development` and `production` branches exist, branch day-to-day feature/fix work off `development` (or `production` for sprint checkpoints per project convention) and promote verified increments through `development -> production -> main/master`.

## 2. Commit Message Guidelines (Conventional Commits)
- Format commit messages and PR titles as `type(scope): concise imperative description` (e.g., `feat(search): add hybrid vector and FTS ranking`, `fix(auth): handle expired session tokens cleanly`).
- Allowed `type` values: `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `ci`, `build`, `revert`, `rfc`, `release`.
- Reference backing issue numbers (`Refs #123` or `Closes #123`) where applicable.

## 3. Working Directory Hygiene
- Ensure the Git working tree is clean (`git status`) before running final verification or declaring a task complete.
- Build outputs (`dist/`, `build/`, `target/`), virtual environments (`.venv/`), caches (`.pytest_cache/`, `.ruff_cache/`, `node_modules/`), and transient session scratch (`.artifacts/`) must be listed in `.gitignore`.

## 4. Feature & Sprint Execution Lifecycle
1. **Discovery**: Review the active issue or sprint tracker under `.artifacts/<session-slug>/`.
2. **Branching**: Pull the latest base branch and checkout a dedicated `feature/<slug>` or `fix/<slug>` branch.
3. **Draft PR**: Push the branch (`git push -u origin <branch>`) and open a linked draft PR (`gh pr create --draft`).
4. **Verification**: Run the `pre-commit-checks` skill before marking the PR ready for review (`gh pr ready`). Never merge to protected branches without user/maintainer approval.
