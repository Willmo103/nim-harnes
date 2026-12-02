#!/usr/bin/env python3
"""
Conversation-to-Skill Miner (`mine_conversation.py`)
====================================================
Parses past conversation logs (.jsonl, .json, .md, .txt) to extract user intents,
executed command sequences, modified file extensions, error-recovery pivots, and
reusable script patterns, emitting structured skill candidates and optionally
scaffolding a progressive-disclosure skill directory.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

SECRET_PATTERNS = [
    (re.compile(r"(Bearer\s+)[A-Za-z0-9._\-]{12,}", re.I), r"\1<REDACTED_TOKEN>"),
    (re.compile(r"(sk-[A-Za-z0-9]{16,})"), "<REDACTED_API_KEY>"),
    (re.compile(r"(api[_-]?key\s*[:=]\s*['\"]?)[A-Za-z0-9._\-]{10,}", re.I), r"\1<REDACTED_KEY>"),
]

USER_PATH_RE = re.compile(r"[A-Za-z]:\\Users\\[^\\\s\"']+|/Users/[^/\s\"']+|/home/[^/\s\"']+")


def sanitize_text(text: str) -> str:
    """Redact tokens/keys and normalize user-specific absolute paths."""
    out = text
    for pat, repl in SECRET_PATTERNS:
        out = pat.sub(repl, out)
    out = USER_PATH_RE.sub("<user-home>", out)
    return out


def parse_jsonl_or_json(path: Path, raw_text: str) -> dict[str, Any]:
    prompts: list[str] = []
    commands: list[str] = []
    files_touched: list[str] = []
    errors_and_pivots: list[str] = []
    tool_counts: Counter[str] = Counter()

    records: list[dict[str, Any]] = []
    if path.suffix.lower() == ".jsonl":
        for line in raw_text.splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
                if isinstance(obj, dict):
                    records.append(obj)
            except json.JSONDecodeError:
                continue
    else:
        try:
            data = json.loads(raw_text)
            if isinstance(data, list):
                records = [r for r in data if isinstance(r, dict)]
            elif isinstance(data, dict):
                for key in ("steps", "messages", "turns", "events"):
                    if isinstance(data.get(key), list):
                        records = [r for r in data[key] if isinstance(r, dict)]
                        break
                if not records:
                    records = [data]
        except json.JSONDecodeError:
            pass

    for rec in records:
        step_type = str(rec.get("type") or rec.get("role") or "")
        content = rec.get("content")
        if step_type in ("USER_INPUT", "user") and isinstance(content, str) and content.strip():
            prompts.append(sanitize_text(content.strip()[:500]))

        if rec.get("status") == "ERROR" and isinstance(content, str):
            errors_and_pivots.append(sanitize_text(content.strip()[:300]))

        tool_calls = rec.get("tool_calls") or []
        if isinstance(tool_calls, list):
            for tc in tool_calls:
                if not isinstance(tc, dict):
                    continue
                tname = str(tc.get("name") or tc.get("tool") or "unknown")
                tool_counts[tname] += 1
                args = tc.get("arguments") or tc.get("args") or tc.get("input") or {}
                if isinstance(args, str):
                    try:
                        args = json.loads(args)
                    except Exception:
                        args = {}
                if isinstance(args, dict):
                    cmd = args.get("CommandLine") or args.get("command") or args.get("cmd")
                    if isinstance(cmd, str) and cmd.strip():
                        commands.append(sanitize_text(cmd.strip()))
                    fpath = args.get("Path") or args.get("file_path") or args.get("path")
                    if isinstance(fpath, str) and fpath.strip():
                        files_touched.append(sanitize_text(fpath.strip()))

        # Handle Claude / .pi content blocks
        if isinstance(content, list):
            for block in content:
                if isinstance(block, dict):
                    btype = block.get("type")
                    if btype == "tool_use":
                        tname = str(block.get("name") or "tool")
                        tool_counts[tname] += 1
                        inp = block.get("input") or {}
                        if isinstance(inp, dict):
                            cmd = inp.get("command") or inp.get("CommandLine")
                            if isinstance(cmd, str):
                                commands.append(sanitize_text(cmd.strip()))
                            fp = inp.get("file_path") or inp.get("path") or inp.get("Path")
                            if isinstance(fp, str):
                                files_touched.append(sanitize_text(fp.strip()))

    return {
        "total_steps": len(records),
        "prompts": prompts,
        "commands": commands,
        "files_touched": files_touched,
        "errors_and_pivots": errors_and_pivots,
        "tool_counts": dict(tool_counts),
    }


def parse_markdown_or_text(raw_text: str) -> dict[str, Any]:
    prompts: list[str] = []
    commands: list[str] = []
    files_touched: list[str] = []
    errors_and_pivots: list[str] = []

    for m in re.finditer(r"<USER_REQUEST>(.*?)</USER_REQUEST>", raw_text, re.S):
        prompts.append(sanitize_text(m.group(1).strip()[:500]))

    for m in re.finditer(r"```(?:bash|sh|powershell|pwsh|ps1|cmd)\s*\n(.*?)```", raw_text, re.S):
        for line in m.group(1).splitlines():
            clean = line.strip()
            if clean and not clean.startswith("#"):
                commands.append(sanitize_text(clean))

    for m in re.finditer(r"(?:[\w./\\-]+\.(?:py|md|json|yaml|yml|toml|pg|gq|ts|js|rs|html))\b", raw_text):
        files_touched.append(sanitize_text(m.group(0)))

    for m in re.finditer(r"(?:Traceback \(most recent call last\):|\[ERROR\]|\[FAIL\]|Error:).*", raw_text):
        errors_and_pivots.append(sanitize_text(m.group(0).strip()[:300]))

    return {
        "total_steps": max(1, len(raw_text.splitlines()) // 20),
        "prompts": prompts[:10],
        "commands": commands,
        "files_touched": list(dict.fromkeys(files_touched)),
        "errors_and_pivots": errors_and_pivots[:15],
        "tool_counts": {"shell_blocks": len(commands)},
    }


def synthesize_candidates(telemetry: dict[str, Any], source_name: str) -> list[dict[str, Any]]:
    exts = Counter(Path(f).suffix.lower() for f in telemetry["files_touched"] if Path(f).suffix)
    cmds = telemetry["commands"]

    candidates: list[dict[str, Any]] = []
    stem_slug = re.sub(r"[^a-z0-9]+", "-", Path(source_name).stem.lower()).strip("-") or "mined-workflow"
    if len(stem_slug) > 48:
        stem_slug = stem_slug[:48].rstrip("-")
    skill_name = f"mined-{stem_slug}" if not stem_slug.startswith("mined-") else stem_slug

    top_exts = ", ".join(f"`{k}` ({v})" for k, v in exts.most_common(5)) or "general workspace files"
    unique_cmds = list(dict.fromkeys(cmds))[:8]
    pivots = list(dict.fromkeys(telemetry["errors_and_pivots"]))[:5]

    candidates.append(
        {
            "name": skill_name,
            "description": (
                f"Execute and validate the {stem_slug.replace('-', ' ')} workflow across {top_exts}. "
                f"Use when the user asks to reproduce or automate tasks matching {stem_slug}."
            )[:1024],
            "workflow_steps": unique_cmds or ["Inspect target files", "Run validation script", "Verify output"],
            "gotchas": pivots or ["Validate inputs and check exit codes before mutating state."],
            "top_extensions": dict(exts.most_common(8)),
            "recommended_tiers": {
                "scripts": ["scripts/run_workflow.py"] if len(unique_cmds) >= 2 else [],
                "references": ["references/domain-notes.md"],
                "templates": ["templates/output.template.md"],
            },
        }
    )
    return candidates


def render_markdown_report(source_path: Path, telemetry: dict[str, Any], candidates: list[dict[str, Any]]) -> str:
    lines = [
        f"# Mined Skill Candidate Report: `{source_path.name}`",
        "",
        f"- **Source Log**: `{source_path}`",
        f"- **Steps / Turns Analyzed**: `{telemetry['total_steps']}`",
        f"- **Commands Extracted**: `{len(telemetry['commands'])}`",
        f"- **Unique Files Touched**: `{len(set(telemetry['files_touched']))}`",
        f"- **Error-Recovery Pivots**: `{len(telemetry['errors_and_pivots'])}`",
        "",
    ]
    for cand in candidates:
        lines.extend(
            [
                f"## Candidate Skill: `{cand['name']}`",
                "",
                f"- **Suggested `description`**: {cand['description']}",
                "",
                "### Extracted Commands / Workflow Steps",
            ]
        )
        for idx, step in enumerate(cand["workflow_steps"], 1):
            lines.append(f"{idx}. `{step}`")
        lines.extend(["", "### Discovered Gotchas & Error Pivots"])
        for g in cand["gotchas"]:
            lines.append(f"- {g}")
        lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Mine reusable Agent Skills from conversation logs.")
    parser.add_argument("--input", type=Path, help="Path to conversation log (.jsonl, .json, .md, .txt)")
    parser.add_argument("--output", type=Path, help="Optional output path for JSON summary")
    parser.add_argument("--report", type=Path, help="Optional output path for Markdown candidate report")
    parser.add_argument("--scaffold-name", help="Optional skill name to immediately scaffold")
    parser.add_argument("--scaffold-dir", type=Path, default=Path("dot-agents/skills"), help="Directory to scaffold into")
    parser.add_argument("--self-test", action="store_true", help="Run built-in self-test")
    args = parser.parse_args()

    if args.self_test:
        sample = '<USER_REQUEST>Build a skill</USER_REQUEST>\n```bash\npy test.py --check\n```\n[ERROR] Missing flag'
        tel = parse_markdown_or_text(sample)
        cands = synthesize_candidates(tel, "sample-session.md")
        assert len(cands) == 1 and cands[0]["name"] == "mined-sample-session"
        print("[OK] mine_conversation.py self-test passed.")
        return 0

    if not args.input or not args.input.exists():
        parser.error("--input must point to an existing conversation log file.")

    raw = args.input.read_text(encoding="utf-8", errors="replace")
    if args.input.suffix.lower() in (".jsonl", ".json"):
        telemetry = parse_jsonl_or_json(args.input, raw)
    else:
        telemetry = parse_markdown_or_text(raw)

    candidates = synthesize_candidates(telemetry, args.input.name)
    payload = {
        "source": str(args.input),
        "telemetry": telemetry,
        "candidates": candidates,
    }

    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(payload, indent=2), encoding="utf-8")
        print(f"[OK] Wrote JSON mining output to: {args.output}")

    md_report = render_markdown_report(args.input, telemetry, candidates)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(md_report, encoding="utf-8")
        print(f"[OK] Wrote Markdown mining report to: {args.report}")

    if args.scaffold_name:
        scaffolder_path = Path(__file__).resolve().parents[2] / "skill-builder" / "scripts" / "scaffold_skill.py"
        import importlib.util

        spec = importlib.util.spec_from_file_location("scaffold_skill", scaffolder_path)
        if spec and spec.loader:
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            out_dir = mod.scaffold_skill(
                args.scaffold_name,
                candidates[0]["description"],
                args.scaffold_dir,
                with_scripts=True,
                with_references=True,
                with_templates=True,
                overwrite=True,
            )
            print(f"[OK] Scaffolded mined skill into: {out_dir}")

    if not args.output and not args.report and not args.scaffold_name:
        print(md_report)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
