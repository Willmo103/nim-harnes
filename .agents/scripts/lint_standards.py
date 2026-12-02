#!/usr/bin/env python3
"""
Unified Standards Linter for `.agents/` and `dot-agents/` (`lint_standards.py`)
===============================================================================
Enforces structural, frontmatter, progressive-disclosure, link, and portability
standards across:
  1. Skills (`skills/*/SKILL.md` and `plugins/*/skills/*/SKILL.md`)
  2. Rules (`rules/*.md` and `plugins/*/rules/*.md`)
  3. Sub-Agents (`agents/*.md` and `plugins/*/agents/*.md`)
  4. Plugins (`plugins/*/plugin.json`)
  5. Prompts (`prompts/*.md`)
  6. Root Entrypoints (`AGENTS.md`, `GEMINI.md`)
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]

SKILL_NAME_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
RULE_FILENAME_RE = re.compile(r"^[A-Z]{2,5}_[0-9]{2}-[a-z0-9]+(-[a-z0-9]+)*\.md$")
VALID_RULE_TRIGGERS = {"always_on", "model_decision", "glob", "manual"}
ALLOWED_PLUGIN_KEYS = {
    "$schema",
    "name",
    "description",
    "logo",
    "suggestedPrompts",
    "displayName",
    "version",
    "disabled",
    "author",
    "agents",
    "skills",
    "rules",
}

FORBIDDEN_PATTERNS = {
    r"\bkb-web\b": "project-specific 'kb-web' coupling",
    r"\bkb_web\b": "project-specific 'kb_web' module path",
    r"\.agent/skills/": "typo '.agent/skills/' (must be '.agents/skills/')",
    r"verify_ui_templates\.py": "reference to non-existent 'verify_ui_templates.py' script",
    r"https://www\.google\.com/search\?q=": "Google redirect wrapper URL instead of canonical URL",
}

RULE_MAX_BYTES = 24_000
SKILL_BODY_WARN_LINES = 200
SKILL_BODY_MAX_LINES = 350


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
            # Strip inline code spans (`...` or ``...``) so example links inside backticks aren't treated as live links
            cleaned_line = re.sub(r"(`+).+?\1", "", line)
            lines.append(cleaned_line)
        else:
            lines.append("")
    return "\n".join(lines)


def parse_frontmatter(text: str) -> tuple[dict[str, str] | None, str, str | None]:
    """Return (frontmatter_dict, body_text, error_msg)."""
    norm = text.replace("\r\n", "\n")
    if not norm.startswith("---\n"):
        return None, norm, "missing opening YAML frontmatter ('---' on line 1)"
    end = norm.find("\n---\n", 4)
    if end < 0:
        return None, norm, "unclosed YAML frontmatter ('---')"
    fm_raw = norm[4:end]
    body = norm[end + 5 :]

    fm: dict[str, str] = {}
    current_key: str | None = None
    for line in fm_raw.splitlines():
        if not line.strip() or line.strip().startswith("#"):
            continue
        if not line.startswith((" ", "\t")) and ":" in line:
            k, v = line.split(":", 1)
            current_key = k.strip()
            val = v.strip()
            if val in (">-", ">", "|", "|-"):
                fm[current_key] = ""
            else:
                fm[current_key] = val.strip("'\"")
        elif current_key is not None and line.startswith((" ", "\t")):
            fm[current_key] = (fm[current_key] + " " + line.strip()).strip()
    return fm, body, None


def check_relative_links(path: Path, text: str, repo_root: Path, errors: list[dict[str, Any]]) -> None:
    rel = str(path.relative_to(repo_root)).replace("\\", "/")
    clean = strip_fenced_code(text)
    for m in re.finditer(r"\[[^\]]+\]\(([^)]+)\)", clean):
        target = m.group(1).strip().split()[0].split("#", 1)[0]
        if not target or target.startswith(("http://", "https://", "mailto:", "file://", "customization://", "conversation://", "sidecar://")):
            continue
        if "{{" in target or "}}" in target or "<" in target:
            continue
        resolved = (path.parent / target).resolve()
        if not resolved.exists():
            # Allow template/distributable AGENTS.md inside dot-agents/ to reference .agents/
            if path.name == "AGENTS.md" and target.startswith(".agents/"):
                alt = (path.parent / target.removeprefix(".agents/")).resolve()
                if alt.exists():
                    continue
            errors.append(
                {
                    "severity": "ERROR",
                    "category": "LINK-PORT",
                    "file": rel,
                    "message": f"broken relative link '{m.group(1)}'",
                }
            )


def lint_skill(skill_md: Path, repo_root: Path, findings: list[dict[str, Any]]) -> None:
    rel = str(skill_md.relative_to(repo_root)).replace("\\", "/")
    text = skill_md.read_text(encoding="utf-8", errors="replace")
    fm, body, err = parse_frontmatter(text)
    if err or fm is None:
        findings.append({"severity": "ERROR", "category": "SKILL-FM", "file": rel, "message": err or "invalid frontmatter"})
        return

    parent_name = skill_md.parent.name
    name = fm.get("name", "")
    desc = fm.get("description", "")

    if not name:
        findings.append({"severity": "ERROR", "category": "SKILL-FM", "file": rel, "message": "missing 'name' in frontmatter"})
    else:
        if not (1 <= len(name) <= 64) or not SKILL_NAME_RE.match(name):
            findings.append(
                {
                    "severity": "ERROR",
                    "category": "SKILL-FM",
                    "file": rel,
                    "message": f"invalid skill name '{name}' (must match ^[a-z0-9]+(-[a-z0-9]+)*$, <=64 chars)",
                }
            )
        if name != parent_name:
            findings.append(
                {
                    "severity": "ERROR",
                    "category": "SKILL-FM",
                    "file": rel,
                    "message": f"skill name '{name}' does not match parent directory '{parent_name}'",
                }
            )

    if not desc:
        findings.append({"severity": "ERROR", "category": "SKILL-FM", "file": rel, "message": "missing 'description' in frontmatter"})
    elif len(desc) > 1024:
        findings.append(
            {
                "severity": "ERROR",
                "category": "SKILL-FM",
                "file": rel,
                "message": f"description length ({len(desc)}) exceeds 1024-char limit",
            }
        )
    elif len(desc) < 40:
        findings.append(
            {
                "severity": "WARNING",
                "category": "SKILL-FM",
                "file": rel,
                "message": f"description is very short ({len(desc)} chars); include both what and when to trigger",
            }
        )

    body_lines = len(body.splitlines())
    if body_lines > SKILL_BODY_MAX_LINES:
        findings.append(
            {
                "severity": "ERROR",
                "category": "SKILL-PD",
                "file": rel,
                "message": f"SKILL.md body has {body_lines} lines (exceeds {SKILL_BODY_MAX_LINES}-line Progressive Disclosure cap)",
            }
        )
    elif body_lines > SKILL_BODY_WARN_LINES:
        findings.append(
            {
                "severity": "WARNING",
                "category": "SKILL-PD",
                "file": rel,
                "message": f"SKILL.md body has {body_lines} lines (target <= {SKILL_BODY_WARN_LINES} lines for shallow activation)",
            }
        )

    # Check if larger skills utilize Tier 3 directories
    has_tier3 = any((skill_md.parent / d).is_dir() for d in ("scripts", "references", "examples", "templates", "docs"))
    if body_lines > 130 and not has_tier3:
        findings.append(
            {
                "severity": "WARNING",
                "category": "SKILL-PD",
                "file": rel,
                "message": f"SKILL.md is {body_lines} lines with no Tier-3 subdirectories (references/, examples/, templates/, scripts/)",
            }
        )

    # /antigravity-guide Pillar 3: Use scripts as black boxes (--help)
    scripts_dir = skill_md.parent / "scripts"
    has_scripts = scripts_dir.is_dir() and any(
        p.is_file() and p.suffix in (".py", ".sh", ".ps1", ".js") for p in scripts_dir.iterdir()
    )
    if has_scripts and "--help" not in body:
        findings.append(
            {
                "severity": "WARNING",
                "category": "SKILL-AGY",
                "file": rel,
                "message": "skill bundles scripts/ but SKILL.md does not instruct the agent to run scripts with '--help' as a black box (/antigravity-guide)",
            }
        )

    # /antigravity-guide Pillar 4: Decision tree / routing table
    if "Decision" not in body and "| :---" not in body:
        findings.append(
            {
                "severity": "WARNING",
                "category": "SKILL-AGY",
                "file": rel,
                "message": "SKILL.md lacks a Decision Tree or routing table section (/antigravity-guide)",
            }
        )


def lint_rule(
    rule_md: Path,
    repo_root: Path,
    findings: list[dict[str, Any]],
    *,
    is_plugin_rule: bool = False,
    is_prompt: bool = False,
) -> None:
    rel = str(rule_md.relative_to(repo_root)).replace("\\", "/")
    raw_bytes = rule_md.read_bytes()
    if len(raw_bytes) > RULE_MAX_BYTES:
        findings.append(
            {
                "severity": "ERROR",
                "category": "RULE-STD",
                "file": rel,
                "message": f"rule file size ({len(raw_bytes)} bytes) exceeds {RULE_MAX_BYTES}-byte truncation cap",
            }
        )
    text = raw_bytes.decode("utf-8", errors="replace")
    if is_plugin_rule:
        if text.startswith("---\n"):
            findings.append(
                {
                    "severity": "WARNING",
                    "category": "PLUGIN-STD",
                    "file": rel,
                    "message": "plugin rules/AGENTS.md should be plain Markdown without YAML frontmatter",
                }
            )
        return

    fm, _body, err = parse_frontmatter(text)
    if err or fm is None:
        findings.append({"severity": "ERROR", "category": "RULE-STD", "file": rel, "message": err or "invalid frontmatter"})
        return
    for req in ("name", "description"):
        if not fm.get(req):
            findings.append({"severity": "ERROR", "category": "RULE-STD", "file": rel, "message": f"missing '{req}' in frontmatter"})

    if not is_prompt:
        if rule_md.name.lower() != "readme.md" and not RULE_FILENAME_RE.match(rule_md.name):
            findings.append(
                {
                    "severity": "WARNING",
                    "category": "RULE-NAME",
                    "file": rel,
                    "message": (
                        f"rule filename '{rule_md.name}' does not follow the standardized "
                        f"<DOMAIN>_<NN>-<kebab-slug>.md naming convention (e.g. DEV_01-core-engineering.md)"
                    ),
                }
            )
        trigger = fm.get("trigger", "")
        if not trigger:
            findings.append(
                {
                    "severity": "ERROR",
                    "category": "RULE-AGY",
                    "file": rel,
                    "message": "missing 'trigger' in rule frontmatter (Antigravity silently ignores rules/*.md without trigger: always_on | model_decision | glob | manual)",
                }
            )
        elif trigger not in VALID_RULE_TRIGGERS:
            findings.append(
                {
                    "severity": "ERROR",
                    "category": "RULE-AGY",
                    "file": rel,
                    "message": f"invalid rule trigger '{trigger}' (expected one of {sorted(VALID_RULE_TRIGGERS)})",
                }
            )
        elif trigger == "glob" and not (fm.get("globs") or fm.get("glob")):
            findings.append(
                {
                    "severity": "ERROR",
                    "category": "RULE-AGY",
                    "file": rel,
                    "message": "rule with 'trigger: glob' must specify 'globs' in frontmatter",
                }
            )


def lint_agent(agent_md: Path, repo_root: Path, findings: list[dict[str, Any]]) -> None:
    rel = str(agent_md.relative_to(repo_root)).replace("\\", "/")
    text = agent_md.read_text(encoding="utf-8", errors="replace")
    fm, body, err = parse_frontmatter(text)
    if err or fm is None:
        findings.append({"severity": "ERROR", "category": "AGENT-STD", "file": rel, "message": err or "invalid frontmatter"})
        return
    for req in ("name", "description", "tools"):
        if not fm.get(req):
            findings.append({"severity": "ERROR", "category": "AGENT-STD", "file": rel, "message": f"missing '{req}' in agent frontmatter"})
    expected_name = agent_md.stem
    if fm.get("name") and fm["name"] != expected_name:
        findings.append(
            {
                "severity": "ERROR",
                "category": "AGENT-STD",
                "file": rel,
                "message": f"agent name '{fm['name']}' does not match filename stem '{expected_name}'",
            }
        )
    if len(body.strip().splitlines()) < 10:
        findings.append(
            {
                "severity": "WARNING",
                "category": "AGENT-STD",
                "file": rel,
                "message": "agent system prompt body is under 10 lines; provide explicit role boundaries and workflow rules",
            }
        )


def lint_plugin(plugin_json: Path, repo_root: Path, findings: list[dict[str, Any]]) -> None:
    rel = str(plugin_json.relative_to(repo_root)).replace("\\", "/")
    try:
        data = json.loads(plugin_json.read_text(encoding="utf-8"))
    except Exception as exc:
        findings.append({"severity": "ERROR", "category": "PLUGIN-STD", "file": rel, "message": f"invalid JSON: {exc}"})
        return

    if not isinstance(data, dict):
        findings.append({"severity": "ERROR", "category": "PLUGIN-STD", "file": rel, "message": "plugin.json root must be an object"})
        return

    unknown_keys = set(data.keys()) - ALLOWED_PLUGIN_KEYS
    if unknown_keys:
        findings.append(
            {
                "severity": "ERROR",
                "category": "PLUGIN-STD",
                "file": rel,
                "message": f"unsupported top-level keys in plugin.json: {sorted(unknown_keys)}",
            }
        )

    for req in ("name", "description"):
        if not data.get(req) or not isinstance(data.get(req), str):
            findings.append({"severity": "ERROR", "category": "PLUGIN-STD", "file": rel, "message": f"missing or non-string '{req}'"})

    if data.get("name") and data["name"] != plugin_json.parent.name:
        findings.append(
            {
                "severity": "WARNING",
                "category": "PLUGIN-STD",
                "file": rel,
                "message": f"plugin name '{data['name']}' differs from directory name '{plugin_json.parent.name}'",
            }
        )

    prompts = data.get("suggestedPrompts")
    if prompts is not None:
        if not isinstance(prompts, list) or len(prompts) > 3:
            findings.append(
                {
                    "severity": "ERROR",
                    "category": "PLUGIN-STD",
                    "file": rel,
                    "message": "suggestedPrompts must be a list of at most 3 strings",
                }
            )


def lint_customization_root(base_dir: Path, repo_root: Path, findings: list[dict[str, Any]]) -> dict[str, int]:
    counts = {"skills": 0, "rules": 0, "agents": 0, "plugins": 0, "prompts": 0}
    if not base_dir.is_dir():
        return counts

    # 1. Skills
    skills_dir = base_dir / "skills"
    if skills_dir.is_dir():
        readme_path = skills_dir / "README.md"
        readme_text = readme_path.read_text(encoding="utf-8", errors="replace") if readme_path.exists() else ""
        for sdir in sorted(skills_dir.iterdir()):
            if sdir.is_dir():
                skill_md = sdir / "SKILL.md"
                if not skill_md.exists():
                    findings.append(
                        {
                            "severity": "ERROR",
                            "category": "SKILL-FM",
                            "file": str(sdir.relative_to(repo_root)).replace("\\", "/"),
                            "message": "skill directory missing SKILL.md",
                        }
                    )
                else:
                    counts["skills"] += 1
                    lint_skill(skill_md, repo_root, findings)
                if readme_path.exists() and sdir.name not in readme_text:
                    findings.append(
                        {
                            "severity": "ERROR",
                            "category": "LINK-PORT",
                            "file": str(readme_path.relative_to(repo_root)).replace("\\", "/"),
                            "message": f"missing catalog entry for skill '{sdir.name}'",
                        }
                    )

    # 2. Rules
    rules_dir = base_dir / "rules"
    if rules_dir.is_dir():
        for rmd in sorted(rules_dir.glob("*.md")):
            counts["rules"] += 1
            lint_rule(rmd, repo_root, findings)

    # 3. Agents
    agents_dir = base_dir / "agents"
    if agents_dir.is_dir():
        for amd in sorted(agents_dir.glob("*.md")):
            if amd.name.lower() == "readme.md":
                continue
            counts["agents"] += 1
            lint_agent(amd, repo_root, findings)

    # 4. Prompts
    sdir = base_dir / "prompts"
    if sdir.is_dir():
        for md in sorted(sdir.glob("*.md")):
            counts["prompts"] += 1
            lint_rule(md, repo_root, findings, is_prompt=True)

    # 5. Plugins
    plugins_dir = base_dir / "plugins"
    if plugins_dir.is_dir():
        for pdir in sorted(plugins_dir.iterdir()):
            if not pdir.is_dir():
                continue
            pjson = pdir / "plugin.json"
            if not pjson.exists():
                findings.append(
                    {
                        "severity": "ERROR",
                        "category": "PLUGIN-STD",
                        "file": str(pdir.relative_to(repo_root)).replace("\\", "/"),
                        "message": "plugin directory missing plugin.json",
                    }
                )
            else:
                counts["plugins"] += 1
                lint_plugin(pjson, repo_root, findings)
            for p_skill in sorted((pdir / "skills").glob("*/SKILL.md")) if (pdir / "skills").is_dir() else []:
                lint_skill(p_skill, repo_root, findings)
            for p_agent in sorted((pdir / "agents").glob("*.md")) if (pdir / "agents").is_dir() else []:
                if p_agent.name.lower() != "readme.md":
                    lint_agent(p_agent, repo_root, findings)
            for p_rule in sorted((pdir / "rules").glob("*.md")) if (pdir / "rules").is_dir() else []:
                lint_rule(p_rule, repo_root, findings, is_plugin_rule=True)

    return counts


def run_linter(repo_root: Path) -> dict[str, Any]:
    findings: list[dict[str, Any]] = []
    totals = {"skills": 0, "rules": 0, "agents": 0, "plugins": 0, "prompts": 0, "files_checked": 0}

    for cust_dir_name in (".agents", "dot-agents", "dot-agents/agents/dot-agents-agent"):
        cdir = repo_root / cust_dir_name
        if cdir.is_dir():
            c = lint_customization_root(cdir, repo_root, findings)
            for k, v in c.items():
                totals[k] += v
            if (cdir / "plugin.json").exists():
                totals["plugins"] += 1
                lint_plugin(cdir / "plugin.json", repo_root, findings)

    # Global file checks (links, @imports, forbidden patterns) relative to repo_root
    skip_parts = {
        ".git",
        "__pycache__",
        ".mypy_cache",
        ".pytest_cache",
        ".ruff_cache",
        "node_modules",
        ".artifacts",
        "model-files",
        "modle-file",
    }
    all_files = [
        p
        for p in repo_root.rglob("*")
        if p.is_file()
        and not (set(p.relative_to(repo_root).parts) & skip_parts)
        and p.name not in ("agents-index.json", "dot-agents_rpr.md")
    ]

    for path in sorted(all_files):
        if path.name in ("lint_standards.py", "check_agents_repo.py"):
            continue
        totals["files_checked"] += 1
        rel = str(path.relative_to(repo_root)).replace("\\", "/")
        text = path.read_text(encoding="utf-8", errors="replace")

        # Forbidden leaks check (skip skill-miner heuristic docs that mention Willmo103/kb-web as an example to avoid)
        for pat, reason in FORBIDDEN_PATTERNS.items():
            m = re.search(pat, text)
            if m:
                ln = text.count("\n", 0, m.start()) + 1
                findings.append(
                    {
                        "severity": "ERROR",
                        "category": "LINK-PORT",
                        "file": f"{rel}:{ln}",
                        "message": f"contains {reason}",
                    }
                )

        if path.suffix.lower() == ".md" and not path.name.endswith(".template.md"):
            if path in (repo_root / "AGENTS.md", repo_root / "GEMINI.md"):
                for m in re.finditer(r"^@([^\s]+)", strip_fenced_code(text), re.M):
                    imp = repo_root / m.group(1)
                    if not imp.exists():
                        findings.append(
                            {
                                "severity": "ERROR",
                                "category": "LINK-PORT",
                                "file": rel,
                                "message": f"@import points to missing file '{m.group(1)}'",
                            }
                        )
            check_relative_links(path, text, repo_root, findings)

    errors = [f for f in findings if f["severity"] == "ERROR"]
    warnings = [f for f in findings if f["severity"] == "WARNING"]

    return {
        "repo_root": str(repo_root).replace("\\", "/"),
        "totals": totals,
        "error_count": len(errors),
        "warning_count": len(warnings),
        "findings": findings,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Lint .agents/ and dot-agents/ standards.")
    parser.add_argument("--root", type=Path, default=ROOT, help="Repository root to lint")
    parser.add_argument("--json", action="store_true", help="Emit JSON report")
    parser.add_argument("--strict", action="store_true", help="Treat warnings as non-zero exit errors")
    args = parser.parse_args()

    report = run_linter(args.root.resolve())
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        for f in report["findings"]:
            print(f"[{f['severity']}] [{f['category']}] {f['file']}: {f['message']}")
        t = report["totals"]
        print(
            f"\n[SUMMARY] Checked {t['files_checked']} files "
            f"(skills={t['skills']}, rules={t['rules']}, agents={t['agents']}, plugins={t['plugins']}, "
            f"prompts={t['prompts']}): "
            f"{report['error_count']} error(s), {report['warning_count']} warning(s)."
        )

    if report["error_count"] > 0 or (args.strict and report["warning_count"] > 0):
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
