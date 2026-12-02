# Script & Template Authoring Patterns for Skills

Bundling executable scripts in `scripts/` and static assets in `templates/` allows an agent to perform deterministic operations in milliseconds without burning thousands of output tokens.

## 1. Python Helper Script Standards (`scripts/*.py`)

1. **Zero External Dependencies by Default**:
   - Prefer Python's standard library (`argparse`, `json`, `pathlib`, `re`, `subprocess`, `sys`, `sqlite3`) so the script runs immediately under `py` or `python3` in any workspace without requiring a virtualenv install first.
2. **Subprocess Safety (`shell=False`)**:
   - Always pass command argument lists (`["git", "status", "--porcelain"]`) to `subprocess.run(..., shell=False)`. Never interpolate user strings into a shell command.
3. **CLI Ergonomics**:
   - Provide a clear `argparse` interface with `--help`.
   - Support `--json` output when returning structured findings to the agent.
   - Support `--self-test` or `--dry-run` whenever practical so the agent can verify the script works before mutating state.
4. **Cross-Platform Path Handling**:
   - Always use `pathlib.Path` and `encoding="utf-8"` on `read_text()` / `write_text()`. Windows defaults to `cp1252` if `encoding` is omitted, which crashes on Unicode box-drawing characters or emojis.

## 2. Template Asset Standards (`templates/*`)

1. **Self-Contained HTML Templates**:
   - Inline CSS and vanilla JavaScript so the HTML file opens directly from `.artifacts/scratch/` via `file://` without a web server or external CDN dependencies.
   - Support Solarized Light (`#fdf6e3` / `#eee8d5`) and Retro Dark (`#002b36` / `#073642`) via `@media (prefers-color-scheme: dark)`.
2. **Markdown & Code Templates**:
   - Use explicit, greppable placeholder tokens (`{{SKILL_NAME}}`, `{{DESCRIPTION}}`) and document every placeholder in the calling `SKILL.md` or scaffolder script.
