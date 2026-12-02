#!/usr/bin/env python3
"""
Portability & Structural Integrity Checker for `.agents/`
=========================================================
Verifies that:
1. Every Markdown file in `.agents/rules/`, `.agents/prompts/`,
   and `.agents/skills/*/SKILL.md` starts with valid `---` YAML frontmatter (`name`, `description`).
2. Every skill directory under `.agents/skills/` is listed in `.agents/skills/README.md`.
3. Every `@path` import in `AGENTS.md` and every relative Markdown link across the repo resolves cleanly.
4. Zero hardcoded project-specific leaks (`kb-web`, `src/kb_web`, `Willmo103/kb-web`, `.agent/skills/`,
   or `google.com/search?q=`) remain anywhere in `.agents/`.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AGENTS_DIR = ROOT / ".agents"

FORBIDDEN_PATTERNS = {
    r"\bkb-web\b": "project-specific 'kb-web' coupling",
    r"\bkb_web\b": "project-specific 'kb_web' module path",
    r"\.agent/skills/": "typo '.agent/skills/' (must be '.agents/skills/')",
    r"verify_ui_templates\.py": "reference to non-existent 'verify_ui_templates.py' script",
    r"https://www\.google\.com/search\?q=": "Google redirect wrapper URL instead of canonical URL",
}


def strip_fenced_code(text: str) -> str:
    lines: list[str] = []
    fence: str | None = None
    for line in text.splitlines():
        m = re.match(r"^\s*(```+|~~~+)", line)
        if m:
            marker = m.group(1)[0]
            if fence is None:
                fence = marker
            elif marker == fence:
                fence = None
            lines.append("")
        elif fence is None:
            lines.append(re.sub(r"(`+).+?\1", "", line))
        else:
            lines.append("")
    return "\n".join(lines)


def check_frontmatter(path: Path, errors: list[str]) -> None:
    text = path.read_text(encoding="utf-8")
    rel = path.relative_to(ROOT)
    if not text.startswith("---\n"):
        errors.append(f"{rel}: missing YAML frontmatter ('---')")
        return
    end = text.find("\n---\n", 4)
    if end < 0:
        errors.append(f"{rel}: unclosed YAML frontmatter")
        return
    fm = text[4:end]
    for req_key in ("name:", "description:"):
        if req_key not in fm:
            errors.append(f"{rel}: frontmatter missing '{req_key}'")


def main() -> int:
    errors: list[str] = []

    # 1. Frontmatter checks on rules, prompts, and SKILL.md files
    fm_targets = (
        list((AGENTS_DIR / "rules").glob("*.md"))
        + list((AGENTS_DIR / "prompts").glob("*.md"))
        + list((AGENTS_DIR / "skills").glob("*/SKILL.md"))
    )
    for p in sorted(fm_targets):
        check_frontmatter(p, errors)

    # 2. Verify all skill directories are indexed in .agents/skills/README.md
    skills_readme = (AGENTS_DIR / "skills" / "README.md").read_text(encoding="utf-8")
    for skill_dir in sorted((AGENTS_DIR / "skills").iterdir()):
        if skill_dir.is_dir():
            if skill_dir.name not in skills_readme:
                errors.append(f".agents/skills/README.md: missing index entry for skill '{skill_dir.name}'")

    # 3. Check all files for forbidden hardcoded leaks and broken links
    skip_parts = {".git", "__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", "node_modules", ".artifacts"}
    all_files = [
        p
        for p in ROOT.rglob("*")
        if p.is_file()
        and not (set(p.parts) & skip_parts)
        and p.name not in ("agents-index.json", "dot-agents_rpr.md", "check_agents_repo.py", "lint_standards.py")
    ]
    for path in sorted(all_files):
        rel = path.relative_to(ROOT)
        text = path.read_text(encoding="utf-8", errors="replace")

        for pat, reason in FORBIDDEN_PATTERNS.items():
            m = re.search(pat, text)
            if m:
                ln = text.count("\n", 0, m.start()) + 1
                errors.append(f"{rel}:{ln}: contains {reason}")

        if path.suffix == ".md" and not path.name.endswith(".template.md"):
            if path == ROOT / "AGENTS.md":
                for m in re.finditer(r"^@([^\s]+)", strip_fenced_code(text), re.M):
                    imp = ROOT / m.group(1)
                    if not imp.exists():
                        errors.append(f"AGENTS.md: @import points to missing file '{m.group(1)}'")

            clean = strip_fenced_code(text)
            for m in re.finditer(r"\[[^\]]+\]\(([^)]+)\)", clean):
                target = m.group(1).strip().split()[0].split("#", 1)[0]
                if not target or target.startswith(("http://", "https://", "mailto:", "file://", "customization://", "conversation://")):
                    continue
                if "{{" in target or "}}" in target or "<" in target:
                    continue
                resolved = (path.parent / target).resolve()
                if not resolved.exists():
                    if path.name == "AGENTS.md" and target.startswith(".agents/"):
                        alt = (path.parent / target.removeprefix(".agents/")).resolve()
                        if alt.exists():
                            continue
                    errors.append(f"{rel}: broken relative link '{m.group(1)}'")

    if errors:
        for e in errors:
            print(f"[FAIL] {e}", file=sys.stderr)
        print(f"\nPortability check failed with {len(errors)} error(s).", file=sys.stderr)
        return 1

    print(f"[OK] All {len(all_files)} files in dot-agents passed frontmatter, link, and repo-portability checks!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
