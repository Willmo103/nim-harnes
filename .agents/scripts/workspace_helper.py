#!/usr/bin/env python3
"""
Safe, cross-platform workspace helper for initializing .artifacts/<session>/
folders and creating linked GitHub issues, feature branches, and draft PRs.
Uses argument lists (shell=False) to prevent shell-quoting and injection bugs.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ARTIFACTS_DIR = Path(".artifacts")


def run_cmd(args: list[str], check: bool = True) -> str:
    """Run a command safely without shell=True and return stdout."""
    result = subprocess.run(args, text=True, capture_output=True, check=False)
    if check and result.returncode != 0:
        cmd_str = " ".join(args)
        print(f"[ERROR] Command failed ({result.returncode}): {cmd_str}\n{result.stderr}", file=sys.stderr)
        sys.exit(result.returncode)
    return result.stdout.strip()


def detect_default_branch() -> str:
    """Detect the repository's default base branch (main, master, development, etc.)."""
    ref = run_cmd(["git", "symbolic-ref", "refs/remotes/origin/HEAD"], check=False)
    if ref and "/" in ref:
        return ref.rsplit("/", 1)[-1]
    for candidate in ("main", "master", "development"):
        verify = run_cmd(["git", "rev-parse", "--verify", candidate], check=False)
        if verify:
            return candidate
    return "main"


def init_session(session_name: str, verbatim_prompt: str) -> Path:
    """Initialize an isolated session directory under .artifacts/."""
    slug = re.sub(r"[^a-zA-Z0-9_-]+", "-", session_name.strip()).strip("-").lower() or "session"
    session_path = ARTIFACTS_DIR / slug
    session_path.mkdir(parents=True, exist_ok=True)

    prompt_file = session_path / "user_prompt.txt"
    prompt_file.write_text(verbatim_prompt + "\n", encoding="utf-8")

    for doc_name, heading in [
        ("implementation-plan.md", f"# Implementation Plan: {session_name}\n\n"),
        ("walkthrough.md", f"# Walkthrough & Verification: {session_name}\n\n"),
        ("after_action_breakdown.md", f"# After-Action Breakdown: {session_name}\n\n"),
    ]:
        doc_path = session_path / doc_name
        if not doc_path.exists():
            doc_path.write_text(heading, encoding="utf-8")

    print(f"[OK] Initialized session artifact directory at: {session_path}")
    return session_path


def create_issue_and_branch(title: str, body: str = "", base_branch: str | None = None) -> tuple[str, str]:
    """Create a GitHub issue, checkout a feature branch, and open a linked draft PR."""
    base = base_branch or detect_default_branch()
    issue_url = run_cmd(["gh", "issue", "create", "--title", title, "--body", body or title])
    print(f"[OK] Created Issue: {issue_url}")

    issue_num = issue_url.rstrip("/").rsplit("/", 1)[-1]
    slug = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")[:30]
    branch_name = f"feature/issue-{issue_num}-{slug}"

    run_cmd(["git", "checkout", "-b", branch_name, base])
    print(f"[OK] Switched to new branch: {branch_name} (base: {base})")

    run_cmd(["git", "push", "-u", "origin", branch_name])
    pr_url = run_cmd([
        "gh", "pr", "create",
        "--draft",
        "--base", base,
        "--title", f"feat: {title} (Closes #{issue_num})",
        "--body", f"Resolves #{issue_num}.\n\n{body}".strip(),
    ])
    print(f"[OK] Opened Draft PR: {pr_url}")
    return branch_name, issue_num


def main() -> int:
    parser = argparse.ArgumentParser(description="Agentic Workspace Helper")
    sub = parser.add_subparsers(dest="command", required=True)

    p_init = sub.add_parser("init-session", help="Initialize .artifacts/<session>/ folder")
    p_init.add_argument("session_name", help="Session slug name")
    p_init.add_argument("prompt", help="Verbatim user prompt initiating the session")

    p_task = sub.add_parser("setup-task", help="Create GitHub issue, branch, and draft PR")
    p_task.add_argument("title", help="Issue and PR title")
    p_task.add_argument("body", nargs="?", default="", help="Issue description body")
    p_task.add_argument("--base", default=None, help="Base branch override (auto-detected if omitted)")

    args = parser.parse_args()
    if args.command == "init-session":
        init_session(args.session_name, args.prompt)
    elif args.command == "setup-task":
        create_issue_and_branch(args.title, args.body, args.base)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
