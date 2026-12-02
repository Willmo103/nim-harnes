#!/usr/bin/env python3
"""
Progressive-Disclosure Skill Scaffolder
=======================================
Scaffolds a compliant Agent Skill directory (`SKILL.md` + optional `scripts/`,
`references/`, `examples/`, and `templates/`) adhering to `agentskills.io`.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

SKILL_NAME_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")


def validate_skill_name(name: str) -> str:
    clean = name.strip()
    if not (1 <= len(clean) <= 64) or not SKILL_NAME_RE.match(clean):
        raise ValueError(
            f"Invalid skill name '{name}'. Must be 1..64 lowercase alphanumeric chars and single hyphens."
        )
    return clean


def scaffold_skill(
    name: str,
    description: str,
    target_dir: Path,
    *,
    with_scripts: bool = False,
    with_references: bool = False,
    with_examples: bool = False,
    with_templates: bool = False,
    overwrite: bool = False,
) -> Path:
    skill_name = validate_skill_name(name)
    desc = " ".join(description.strip().split())
    if not (10 <= len(desc) <= 1024):
        raise ValueError("Skill description must be between 10 and 1024 characters.")

    skill_root = target_dir / skill_name
    if skill_root.exists() and not overwrite:
        raise FileExistsError(f"Skill directory already exists: {skill_root} (pass --overwrite to replace)")

    skill_root.mkdir(parents=True, exist_ok=True)
    title = " ".join(part.capitalize() for part in skill_name.split("-"))

    resource_links: list[str] = []

    if with_references:
        ref_dir = skill_root / "references"
        ref_dir.mkdir(exist_ok=True)
        ref_file = ref_dir / "reference-guide.md"
        ref_file.write_text(
            f"# {title} — Deep Reference Guide\n\n"
            "Detailed specifications, edge-case tables, and architectural rationale loaded on demand.\n",
            encoding="utf-8",
        )
        resource_links.append("- **Reference Guide**: [references/reference-guide.md](references/reference-guide.md)")

    if with_examples:
        ex_dir = skill_root / "examples"
        ex_dir.mkdir(exist_ok=True)
        ex_file = ex_dir / "usage-examples.md"
        ex_file.write_text(
            f"# {title} — Usage Examples\n\n"
            "End-to-end reference implementations and walkthroughs.\n",
            encoding="utf-8",
        )
        resource_links.append("- **Usage Examples**: [examples/usage-examples.md](examples/usage-examples.md)")

    if with_templates:
        tpl_dir = skill_root / "templates"
        tpl_dir.mkdir(exist_ok=True)
        tpl_file = tpl_dir / "starter.template.md"
        tpl_file.write_text(
            f"# {title} Starter Template\n\nReplace placeholders with project-specific values.\n",
            encoding="utf-8",
        )
        resource_links.append("- **Starter Template**: [templates/starter.template.md](templates/starter.template.md)")

    if with_scripts:
        scr_dir = skill_root / "scripts"
        scr_dir.mkdir(exist_ok=True)
        scr_file = scr_dir / "run_helper.py"
        scr_file.write_text(
            "#!/usr/bin/env python3\n"
            f'"""CLI helper for the {skill_name} skill."""\n\n'
            "from __future__ import annotations\n"
            "import argparse\n\n"
            "def main() -> int:\n"
            f'    parser = argparse.ArgumentParser(description="{title} helper")\n'
            '    parser.add_argument("--self-test", action="store_true", help="Run self-test")\n'
            "    args = parser.parse_args()\n"
            "    if args.self_test:\n"
            f'        print("[OK] {skill_name} helper self-test passed.")\n'
            "    return 0\n\n"
            'if __name__ == "__main__":\n'
            "    raise SystemExit(main())\n",
            encoding="utf-8",
        )
        resource_links.append("- **Helper Script**: [scripts/run_helper.py](scripts/run_helper.py)")

    resources_section = ""
    if resource_links:
        resources_section = "\n## On-Demand Resources\n\n" + "\n".join(resource_links) + "\n"

    skill_md = (
        f"---\n"
        f"name: {skill_name}\n"
        f"description: >-\n"
        f"  {desc}\n"
        f"---\n\n"
        f"# {title}\n\n"
        f"{desc}\n\n"
        f"## When to Use\n\n"
        f"- Activate this skill when the user requests tasks matching `{skill_name}`.\n\n"
        f"## Steps\n\n"
        f"1. **Inspect Context**: Read the target files and validate inputs.\n"
        f"2. **Execute Workflow**: Follow the domain steps and invoke bundled scripts if present.\n"
        f"3. **Verify Output**: Run validation checks before reporting completion.\n"
        f"{resources_section}\n"
        f"## Gotchas\n\n"
        f"- Keep `SKILL.md` under 350 lines; place lengthy reference material in `references/` or `examples/`.\n"
    )
    (skill_root / "SKILL.md").write_text(skill_md, encoding="utf-8")
    return skill_root


def main() -> int:
    parser = argparse.ArgumentParser(description="Scaffold a progressive-disclosure Agent Skill.")
    parser.add_argument("--name", help="Lowercase kebab-case skill name (1..64 chars)")
    parser.add_argument("--description", help="Skill description (what it does + when to use it)")
    parser.add_argument("--target-dir", type=Path, default=Path(".agents/skills"), help="Parent skills directory")
    parser.add_argument("--with-scripts", action="store_true", help="Create scripts/ subdirectory")
    parser.add_argument("--with-references", action="store_true", help="Create references/ subdirectory")
    parser.add_argument("--with-examples", action="store_true", help="Create examples/ subdirectory")
    parser.add_argument("--with-templates", action="store_true", help="Create templates/ subdirectory")
    parser.add_argument("--overwrite", action="store_true", help="Overwrite existing skill directory")
    parser.add_argument("--self-test", action="store_true", help="Run built-in validation test")
    args = parser.parse_args()

    if args.self_test:
        assert validate_skill_name("my-valid-skill-1") == "my-valid-skill-1"
        print("[OK] scaffold_skill.py self-test passed.")
        return 0

    if not args.name or not args.description:
        parser.error("--name and --description are required unless --self-test is passed.")

    try:
        out = scaffold_skill(
            args.name,
            args.description,
            args.target_dir,
            with_scripts=args.with_scripts,
            with_references=args.with_references,
            with_examples=args.with_examples,
            with_templates=args.with_templates,
            overwrite=args.overwrite,
        )
        print(f"[OK] Scaffolded skill at: {out}")
        return 0
    except Exception as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
