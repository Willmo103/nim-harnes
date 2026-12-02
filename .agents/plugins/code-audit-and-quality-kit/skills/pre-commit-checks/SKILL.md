---
name: pre-commit-checks
description: Runs pre-commit validation (dependency sync, unit/integration test suite, linter/formatter checks, optional doc/RFC checks, and git status hygiene) for any repository.
---

# Pre-Commit Checks Skill

Use this skill before committing code, marking a draft PR ready for review, or requesting final UAT sign-off. Detect the active project stack from the repository root and run the matching checks:

## 1. Python Repositories (`pyproject.toml` / `uv.lock` / `requirements.txt`)

```bash
# 1. Synchronize environment
uv sync

# 2. Run test suite
uv run pytest

# 3. Run formatter & linter checks
uv run ruff check .

# 4. Run custom build script if present
if [ -f build.py ]; then uv run python build.py; fi
```

## 2. Rust Repositories (`Cargo.toml`)

```bash
cargo fmt --all --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
```

## 3. Node / TypeScript Repositories (`package.json`)

```bash
npm run lint --if-present
npm test --if-present
npm run build --if-present
```

## 4. Documentation, RFC & Working-Tree Hygiene (All Repositories)

```bash
# Run documentation / RFC verifier if present
if [ -f scripts/check-docs.py ]; then python3 scripts/check-docs.py; fi
if [ -f .agents/scripts/check_agents_repo.py ]; then python3 .agents/scripts/check_agents_repo.py; fi

# Confirm clean working tree and no untracked scratch leaks
git status
```

---

## Decision Tree: Pre-Commit Validation Pipeline

| Repository Type | Primary Linter / Check Command | Secondary Test / Hygiene Gate |
| :--- | :--- | :--- |
| `dot-agents` workspace or customization repo | `py dot_agents_cli.py lint --strict` | `py .agents/scripts/check_agents_repo.py` & `git status --short` |
| Python service / library (`pyproject.toml`) | `ruff check .` & `ruff format --check .` | `pytest` & `git status --short` |
| Multi-language / full-stack project | Language-specific linter + formatter | Unit/integration test suite + `AG_01` artifact isolation check |
